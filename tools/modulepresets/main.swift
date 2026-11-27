import Foundation
// R MODULE PRESETS on Linux: every 500-series module's factory presets (Catalog/ModuleFactoryPresets.swift
// and Catalog/ModulePresets*.swift) and every factory chain (Catalog/FactoryChains.swift), checked
// against the real parameter map and rendered through the real DSP.
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: @autoclosure () -> String) { if ok { passed += 1 } else { failed.append(msg()) } }
let verbose = ProcessInfo.processInfo.environment["MP_VERBOSE"] != nil

func render(_ d: ProcessorDescriptor, _ values: ParameterValues, _ input: ([Float], [Float]), dryWet: Double) -> ([Float], [Float]) {
    let p = d.make()
    p.prepare(sampleRate: KD.rate, maximumFrames: KD.frames)
    for s in d.parameters { p.setParameter(s.id, value: values[s.id] ?? s.defaultValue) }
    p.reset()
    var l = input.0, r = input.1
    let fl = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames), fr = UnsafeMutablePointer<Float>.allocate(capacity: KD.frames)
    defer { fl.deallocate(); fr.deallocate() }
    // The rack's Dry/Wet law (SlotNode): the MixLaw share, dry + wet = 1 for in-phase modules,
    // equal power for the rest.
    let w = MixLaw.wet(Float(dryWet))
    let (gd, gw): (Float, Float) = d.dryWetIsCorrelated ? (1 - w, w) : (cos(w * .pi / 2), sin(w * .pi / 2))
    var i = 0
    while i < l.count {
        let n = min(KD.frames, l.count - i)
        for k in 0..<n { fl[k] = l[i + k]; fr[k] = r[i + k] }
        p.process(StereoBlock(left: fl, right: fr, frames: n))
        for k in 0..<n { l[i + k] = l[i + k] * gd + fl[k] * gw; r[i + k] = r[i + k] * gd + fr[k] * gw }
        i += n
    }
    return (l, r)
}
func rmsDB(_ s: ([Float], [Float])) -> Double {
    var a = 0.0
    for i in 0..<s.0.count { a += Double(s.0[i] * s.0[i] + s.1[i] * s.1[i]) }
    return 10 * log10(max(a / Double(2 * s.0.count), 1e-20))
}
func peakDB(_ s: ([Float], [Float])) -> Double {
    var m: Float = 0
    for i in 0..<s.0.count { m = max(m, abs(s.0[i]), abs(s.1[i])) }
    return 20 * log10(Double(max(m, 1e-10)))
}
func finite(_ s: ([Float], [Float])) -> Bool { !s.0.contains { !$0.isFinite } && !s.1.contains { !$0.isFinite } }

/// The program material at a mixing level: −18 dBFS RMS (KD.music is −12), peaks near −6.
let music: ([Float], [Float]) = (KD.music.0.map { $0 * 0.5 }, KD.music.1.map { $0 * 0.5 })
let dryRMS = rmsDB(music)
// Modules whose job is not level-neutral sound: meters, generators, solo / listen modes.
let levelFree: Set<String> = ["danger.test", "danger.split", "danger.tuner", "danger.scope", "danger.trim", "danger.restore"]
/// Modules made to raise the level (limiters, the mastering module): −3 … +10 dB.
let loudness: Set<String> = ["danger.brick", "danger.master"]
/// Presets meant to be silent or to change level by design, with the reason.
let byDesign: [String: String] = [
    "danger.tuner|Tune Silently": "MUTE silences the track while tuning",
    "danger.rotary|Driven Rock Organ": "the cabinet's DRIVE switch adds level and the module has no output control",
]

// MARK: Presets: one parameter map
let all = ModuleFactoryPresets.all
for d in EffectCatalog.all {
    let list = ModuleFactoryPresets.presets(for: d.typeID)
    let minimum = d.category == .metering || d.category == .utility ? 2 : 5
    check(list.count >= minimum, "\(d.displayName): \(list.count) presets, wants \(minimum)+")
    check(Set(list.map(\.name)).count == list.count, "\(d.displayName): preset names repeat")
}
let listed = Set(EffectCatalog.all.map(\.typeID))
check(all.allSatisfy { listed.contains($0.typeID) }, "every preset is for a listed module")
check(Set(all.map(\.id)).count == all.count, "preset ids are unique")
for p in all {
    guard let d = EffectCatalog.descriptor(for: p.typeID) else { continue }
    for (key, v) in p.values {
        if key == ModuleFactoryPresets.dryWetKey { check(v >= 0 && v <= 1, "\(d.displayName) · \(p.name): Dry/Wet \(v)"); continue }
        guard let s = d.spec(ParameterID(key)) else { check(false, "\(d.displayName) · \(p.name): no control \(key)"); continue }
        check(v >= s.minimum && v <= s.maximum, "\(d.displayName) · \(p.name): \(key) = \(v) outside \(s.minimum)…\(s.maximum)")
        check(!s.isSwitch || v == v.rounded(), "\(d.displayName) · \(p.name): switch \(key) = \(v)")
        check(!ModuleFactoryPresets.keepsCurrent(s.id), "\(d.displayName) · \(p.name): sets the set-up control \(key)")
    }
    check(!p.values.isEmpty, "\(d.displayName) · \(p.name): sets nothing")
    // The load path: defaults + preset, set-up controls kept from the current state.
    var current = d.defaults
    for s in d.parameters where ModuleFactoryPresets.keepsCurrent(s.id) && s.maximum > s.minimum { current[s.id] = s.maximum }
    let v = ModuleFactoryPresets.values(p, descriptor: d, current: current)
    check(d.parameters.allSatisfy { s in v[s.id] != nil }, "\(d.displayName) · \(p.name): a control has no value")
    check(d.parameters.filter { ModuleFactoryPresets.keepsCurrent($0.id) }.allSatisfy { v[$0.id] == current[$0.id] }, "\(d.displayName) · \(p.name): set-up control moved")
    check(ModuleFactoryPresets.dryWet(p, current: 0.42) == (p.values[ModuleFactoryPresets.dryWetKey] ?? 0.42), "\(d.displayName) · \(p.name): Dry/Wet")
}

// MARK: Presets: rendered
if verbose {
    for d in EffectCatalog.all {
        let out = render(d, d.defaults, music, dryWet: 1)
        print(String(format: "DEFAULT %+6.1f dB  %@", rmsDB(out) - dryRMS, d.displayName))
    }
}
var levelReport: [(String, Double)] = []
for p in all {
    guard let d = EffectCatalog.descriptor(for: p.typeID) else { continue }
    let v = ModuleFactoryPresets.values(p, descriptor: d, current: d.defaults)
    let out = render(d, v, music, dryWet: ModuleFactoryPresets.dryWet(p, current: 1))
    let label = "\(d.displayName) · \(p.folder) · \(p.name)"
    check(finite(out), "\(label): NaN / inf")
    let delta = rmsDB(out) - dryRMS, peak = peakDB(out)
    levelReport.append((label, delta))
    if verbose { print(String(format: "%+6.1f dB  peak %+5.1f  %@", delta, peak, label)) }
    if byDesign["\(p.typeID)|\(p.name)"] != nil {
        check(finite(out), "\(label): NaN / inf")
    } else if loudness.contains(d.typeID) {
        check(delta > -3 && delta < 10, String(format: "%@: level %+.1f dB against the dry signal (wants −3 … +10)", label, delta))
        check(peak < 0.5, String(format: "%@: peak %+.1f dBFS", label, peak))
    } else if !levelFree.contains(d.typeID) {
        check(delta > -9 && delta < 6, String(format: "%@: level %+.1f dB against the dry signal (wants −9 … +6)", label, delta))
        check(peak < 6, String(format: "%@: peak %+.1f dBFS", label, peak))
    } else {
        check(delta > -60, String(format: "%@: silent (%+.1f dB)", label, delta))
    }
}


// MARK: Chains
let chains = FactoryChains.all
check(Set(chains.map(\.id)).count == chains.count, "chain ids are unique")
check(chains.allSatisfy { FactoryChains.folders.contains($0.folder) }, "every chain is in a listed folder")
check(FactoryChains.audioPatchFolders.allSatisfy { folder in FactoryChains.audioPatchChains.contains { $0.folder == folder } }, "each audio patch folder contains patches")
check(FactoryChains.folders.allSatisfy { !FactoryChains.chains(in: $0).isEmpty }, "no empty chain folder")
let stockPanels: Set<String> = ["danger.redclip"]
for c in chains {
    let label = "chain \(c.name)"
    check(!c.modules.isEmpty && c.modules.count <= 8, "\(label): \(c.modules.count) modules (1 … 8)")
    check(!c.notes.isEmpty, "\(label): no notes")
    var signal = music
    var loud = false
    for m in c.modules {
        if stockPanels.contains(m.typeID) { continue }
        check(listed.contains(m.typeID), "\(label): \(m.typeID) is not a listed module")
        guard let d = EffectCatalog.descriptor(for: m.typeID) else { continue }
        if let name = m.preset { check(ModuleFactoryPresets.presets(for: m.typeID).contains { $0.name == name }, "\(label): \(d.displayName) has no preset \(name)") }
        for (key, v) in m.values {
            guard let spec = d.spec(ParameterID(key)) else { check(false, "\(label): \(d.displayName) has no control \(key)"); continue }
            check(v >= spec.minimum && v <= spec.maximum, "\(label): \(key) = \(v) out of range")
        }
        guard let s = FactoryChains.settings(m) else { check(false, "\(label): \(m.typeID) has no settings"); continue }
        signal = render(d, s.values, signal, dryWet: s.dryWet)
        if loudness.contains(m.typeID) { loud = true }
    }
    check(finite(signal), "\(label): NaN / inf")
    let delta = rmsDB(signal) - dryRMS, peak = peakDB(signal)
    if verbose { print(String(format: "%+6.1f dB  peak %+5.1f  %@", delta, peak, label)) }
    if c.folder == "FX SENDS" {
        // Fully wet: only the effect comes out, quieter than the dry signal.
        check(delta > -18 && delta < 6 && peak < 6, String(format: "%@: level %+.1f dB, peak %+.1f (wants −18 … +6)", label, delta, peak))
    } else if loud {
        check(delta > -3 && delta < 10 && peak < 0.5, String(format: "%@: level %+.1f dB, peak %+.1f", label, delta, peak))
    } else {
        check(delta > -9 && delta < 6 && peak < 6, String(format: "%@: level %+.1f dB, peak %+.1f (wants −9 … +6)", label, delta, peak))
    }
}

// MARK: Calibration aid (MP_CALIBRATE=1): the output-control value that brings a preset within
// ±1 dB of the dry level, for presets outside ±3 dB. Prints suggestions only.
if ProcessInfo.processInfo.environment["MP_CALIBRATE"] != nil {
    let outNames = ["output", "level", "master", "volume", "makeup", "gain"]
    for p in all {
        guard let d = EffectCatalog.descriptor(for: p.typeID), !levelFree.contains(d.typeID) else { continue }
        let base = ModuleFactoryPresets.values(p, descriptor: d, current: d.defaults)
        let dw = ModuleFactoryPresets.dryWet(p, current: 1)
        let delta = rmsDB(render(d, base, music, dryWet: dw)) - dryRMS
        guard abs(delta) > 3 else { continue }
        let prefix = d.typeID == "danger.glow" ? ["gain"] : outNames
        guard let spec = prefix.lazy.compactMap({ n in d.parameters.first { $0.id.rawValue.split(separator: ".").last.map(String.init) == n } }).first else {
            print("CAL \(d.displayName) · \(p.name): \(String(format: "%+.1f", delta)) no output control"); continue
        }
        var lo = spec.minimum, hi = spec.maximum
        func at(_ x: Double) -> Double { var v = base; v[spec.id] = x; return rmsDB(render(d, v, music, dryWet: dw)) - dryRMS }
        let rising = at(hi) > at(lo)
        for _ in 0..<22 { let m = (lo + hi) / 2; if (at(m) < 0) == rising { lo = m } else { hi = m } }
        let x = ((lo + hi) / 2 * 2).rounded() / 2
        print("CAL \(p.typeID)|\(p.name)|\(spec.id.rawValue)|\(x)|was \(String(format: "%+.1f", delta)) now \(String(format: "%+.1f", at(x)))")
    }
}

print("modulepresets: \(passed) passed, \(failed.count) failed (\(all.count) presets on \(Set(all.map(\.typeID)).count) modules, \(chains.count) chains)")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
