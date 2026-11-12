import Foundation
// Stock plug-ins whose state the song keeps (PRISM EQ, DOWNSHIFT, Quick Sampler, every kit effect
// and instrument): each control at min / mid / max written the way the host writes it
// (StockStateWriter), rendered by the real DSP (PluginDSPSelfTest's rigs and inputs), measured.
let only = ProcessInfo.processInfo.environment["KD_ONLY"]
AudioRandom.fixedSeed = 0x5EED_DA7A
/// Kit effects: the real processor (as PluginDSPSelfTest.kitEffect builds it) fed the program
/// material, the 1 kHz tone and silence, two seconds each.
let kitEffectMakers: [String: () -> KitEffectDSP] = Dictionary(uniqueKeysWithValues: KitSelfTest.allEffects.map { ($0.0, $0.1) })
func kitEffect(_ rig: PluginDSPSelfTest.Rig, _ state: Data?) -> (KD.Shot, KD.Tone)? {
    guard let make = kitEffectMakers[rig.name], let index = KitParamCatalog.byType[rig.typeID] else { return nil }
    func run(_ input: ([Float], [Float])) -> ([Float], [Float]) {
        let values = PluginDSPSelfTest.kitValues(index, state)
        let dsp = make()
        let proc = KitEffectProcessor(typeID: rig.typeID, index: index, dsp: dsp, mailbox: KitMailbox(values: values))
        proc.prepare(sampleRate: KD.rate, maximumFrames: KD.frames)
        let extras = KitState.decoded(state)?.extras ?? KitExtras()
        if rig.name == "TRUEPHASE EQ" { dsp.take(TruePhaseEQ.kernel(values, sampleRate: KD.rate)) }
        if rig.name == "MIRROR EQ" { dsp.take(MirrorEQ.kernel(curve: MirrorEQ.curve(values: values, extras: extras), sampleRate: KD.rate)) }
        var l = input.0, r = input.1
        let fl = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames)
        defer { fl.deallocate(); fr.deallocate() }
        var i = 0
        while i < l.count {
            let n = min(KD.frames, l.count - i)
            for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
            proc.process(StereoBlock(left: fl, right: fr, frames: n))
            for k in 0..<n { l[i + k] = fl[k]; r[i + k] = fr[k] }
            i += n
        }
        return (l, r)
    }
    let m = run(KD.music), s = run(KD.sine), z = run(KD.silence)
    var t = KD.tone(s.0, s.1)
    t.floor = KD.floor(z.0, z.1)
    return (KD.shot(m.0, m.1), t)
}
/// Kit instruments: the real synth host (as PluginDSPSelfTest.kitInstrument builds it), three
/// seconds of playing: synths a held C3, E3 joining legato, G3, the mod wheel and a bend, all off
/// with a release tail; drum kits every piece (35 … 62) for 100 ms each.
let instrumentMakers: [String: (() -> KitSynthDSP, Bool)] = Dictionary(uniqueKeysWithValues: KitInstrumentList.all.map { ($0.0, ($0.1, $0.3 == nil)) })
func phrase(drums: Bool) -> [(at: Int, bytes: (UInt8, UInt8, UInt8))] {
    let s = Int(KD.rate)
    var out: [(at: Int, bytes: (UInt8, UInt8, UInt8))] = []
    if drums {
        for n in 35...62 {
            let at: Int = (n - 35) * s / 10
            out.append((at, (0x90, UInt8(n), 110)))
            out.append((at + s * 8 / 100, (0x80, UInt8(n), 0)))
        }
        return out
    }
    let at: [Int] = [0, s * 3 / 10, s * 6 / 10, s * 7 / 10, s * 12 / 10, s * 13 / 10, s * 15 / 10, s * 22 / 10]
    let bytes: [(UInt8, UInt8, UInt8)] = [(0x90, 48, 100), (0xB0, 1, 100), (0x90, 52, 90), (0x80, 48, 0), (0x90, 55, 100), (0x80, 52, 0), (0xE0, 0, 100), (0x80, 55, 0)]
    for k in at.indices { out.append((at[k], bytes[k])) }
    return out
}
func kitInstrument(_ rig: PluginDSPSelfTest.Rig, _ state: Data?) -> (KD.Shot, KD.Tone)? {
    guard let (make, drums) = instrumentMakers[rig.name], let index = KitParamCatalog.byType[rig.typeID] else { return nil }
    let host = KitSynthHost(index: index, dsp: make(), mailbox: KitMailbox(values: PluginDSPSelfTest.kitValues(index, state)))
    let clock = HostClockBox()
    clock.sampleRate = KD.rate
    host.prepare(sampleRate: KD.rate, maximumFrames: KD.frames, clock: clock)
    let notes = phrase(drums: drums)
    let total = drums ? Int(3.2 * KD.rate) : KD.count + Int(KD.rate)
    let bl = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames), br = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames)
    let events = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 16)
    defer { bl.deallocate(); br.deallocate(); events.deallocate() }
    var l: [Float] = [], r: [Float] = []
    var n = 0
    while n < total {
        let frames = min(KD.frames, total - n)
        var count = 0
        for e in notes where e.at >= n && e.at < n + frames && count < 16 {
            events[count] = AUv3Unit.MIDIEventBytes(sampleOffset: Int32(e.at - n), length: 3, b0: e.bytes.0, b1: e.bytes.1, b2: e.bytes.2)
            count += 1
        }
        host.render(StereoBlock(left: bl, right: br, frames: frames), midi: UnsafePointer(events), midiCount: count)
        for i in 0..<frames { l.append(bl[i]); r.append(br[i]) }
        n += frames
    }
    return (KD.shot(l, r, skip: 0), KD.Tone(wobbleCents: 0, amDB: 0))
}
func measure(_ rig: PluginDSPSelfTest.Rig, _ state: Data?) -> (KD.Shot, KD.Tone) {
    if let k = kitEffect(rig, state) { return k }
    if let k = kitInstrument(rig, state) { return k }
    let out = rig.render(state, nil)
    let l = stride(from: 0, to: out.count, by: 2).map { out[$0] }, r = stride(from: 1, to: out.count, by: 2).map { out[$0] }
    return (KD.shot(l, r, skip: 0.05), KD.Tone(wobbleCents: 0, amDB: 0))
}
func mid(_ s: ParameterSpec) -> Double {
    if !s.stepNames.isEmpty { return (s.minimum + s.maximum / 2).rounded() }
    if s.taper == .logarithmic && s.minimum > 0 { return sqrt(s.minimum * s.maximum) }
    return (s.minimum + s.maximum) / 2
}
let wetWords = ["MIX", "DEPTH", "AMOUNT", "AMT", "WET", "BLEND", "INTENSITY", "FEEDBACK", "LEVEL", "DRIVE", "MOD"]
var weak: [String] = []
for rig in PluginDSPSelfTest.rigs where only == nil || rig.name == only {
    if rig.name == "PITCHLINE" { continue }   // audited in its own pass
    KD.countMoments = instrumentMakers[rig.name] != nil
    print("== \(rig.name)")
    for s in rig.params {
        if PluginDSPSelfTest.inaudible[s.id.rawValue] != nil { continue }
        func write(_ values: [ParameterID: Double], into base: Data?) -> Data? {
            var st = base
            for (k, v) in values { st = StockStateWriter.write(typeID: rig.typeID, k, v, into: st) ?? st }
            return st
        }
        func pair(_ base: Data?) -> KD.Delta? {
            guard let a = StockStateWriter.write(typeID: rig.typeID, s.id, s.minimum, into: base),
                  let b = StockStateWriter.write(typeID: rig.typeID, s.id, s.maximum, into: base) else { return nil }
            return KD.delta(measure(rig, a), measure(rig, b))
        }
        guard var full = pair(rig.base), let md = StockStateWriter.write(typeID: rig.typeID, s.id, mid(s), into: rig.base),
              let lo = StockStateWriter.write(typeID: rig.typeID, s.id, s.minimum, into: rig.base) else { print("  (not writable) \(s.label)"); continue }
        let half = KD.delta(measure(rig, lo), measure(rig, md))
        var ctx = ""
        if full.score < 3 {
            var wet: [ParameterID: Double] = [:]
            for o in rig.params where o.id != s.id && o.stepNames.isEmpty && wetWords.contains(where: { o.label.uppercased().contains($0) }) {
                wet[o.id] = o.minimum + (o.maximum - o.minimum) * 0.8
            }
            let options = KD.contexts(rig.params, except: s.id, wet: wet)
            var chosen: (String, [ParameterID: Double])? = nil
            for depth in 0..<2 where full.score < 3 {
                let start = chosen
                for (name, extra) in options {
                    var base = start?.1 ?? [:]
                    if let start, extra.keys.contains(where: { start.1[$0] != nil }) { continue }
                    for (k, v) in extra { base[k] = v }
                    if let alt = pair(write(base, into: rig.base)), alt.score > full.score {
                        full = alt; chosen = ((start.map { $0.0 + ", " } ?? "") + name, base); ctx = " (with \(chosen!.0))"
                    }
                    if full.score >= 3 { break }
                }
                if depth == 0 && chosen == nil { break }
            }
        }
        let flag = full.score < 1.5 ? "WEAK" : (full.score < 3 ? "low " : "    ")
        print("  \(flag) \(s.label.padding(toLength: 14, withPad: " ", startingAt: 0)) [\(s.id.rawValue)] min→max: \(full.text)  | min→mid \(String(format: "%.1f", half.score))\(ctx)")
        if full.score < 3 { weak.append("\(rig.name) \(s.label) [\(s.id.rawValue)]: score \(String(format: "%.2f", full.score))  \(full.text)\(ctx)") }
    }
}
print("\nWEAK / LOW (score under 3):")
for w in weak { print("  " + w) }
