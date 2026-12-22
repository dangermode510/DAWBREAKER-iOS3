import Foundation
// R SOUND LOCK, MS26: the voice bank (Stock/MS26/MSMS26VoiceBank.swift and its SIMD voice lanes)
// in POLY with INIT and every factory patch, installed as the engine installs a patch
// (AudioEngineHost.applyPresetValues), playing the phrase and range scripts (lock.swift) in the
// uneven block pattern. Notes reach the voices at the start of the block they fall in, as a knob
// does (AudioEngineHost.renderFrames); the bank's Double output is hashed before any conversion.
// The sequencer, the face's bend and mod wheel and the host's output stage are not part of the
// bank. SL_ONLY=NAME for one patch.
AudioRandom.fixedSeed = 0x26_26
let only = ProcessInfo.processInfo.environment["SL_ONLY"]
let t0 = Date()

/// A patch as the engine installs it.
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

let lb = UnsafeMutablePointer<Double>.allocate(capacity: SoundLock.maxBlock), rb = UnsafeMutablePointer<Double>.allocate(capacity: SoundLock.maxBlock)

func play(_ p: MS26Patch, _ script: (name: String, frames: Int, events: [SoundLock.Event])) -> String {
    let state = MS26PlayState()
    state.reset(polyphonic: true)
    state.change { $0.sampleRate = SoundLock.rate }
    let bank = MS26VoiceBank(maxFrames: SoundLock.maxBlock)
    var h = SoundLock.Hash()
    var i = 0, b = 0, first = true
    var held = Set<UInt8>()
    while i < script.frames {
        let n = min(SoundLock.blocks[b % SoundLock.blocks.count], script.frames - i)
        for e in script.events where e.at >= i && e.at < i + n {
            let kind = e.bytes.0 & 0xF0
            if kind == 0x90 && e.bytes.2 > 0 { _ = state.press(e.bytes.1, velocity: e.bytes.2); held.insert(e.bytes.1) }
            else if kind == 0x80 || kind == 0x90 { _ = state.release(e.bytes.1); held.remove(e.bytes.1) }
            else if kind == 0xB0 && e.bytes.1 == 123 { for k in held { _ = state.release(k) }; held.removeAll() }
        }
        for k in 0..<n { lb[k] = 0; rb[k] = 0 }
        bank.follow(state, parameters: p.values, routing: p.routing, flags: p.flags, espNeeded: p.espNeeded)
        if bank.needsRendering(initialGainOn: p.values[MS26ParamID.initialGain.rawValue] > 0.0001, flags: p.flags) {
            bank.prepareVoices(parameters: first ? p.values : nil, routing: first ? p.routing : nil, flags: p.flags, espNeeded: p.espNeeded)
            bank.render(start: 0, end: n, panPatched: p.flags.panPatched, left: lb, right: rb)
            first = false
        } else if first {
            bank.prepareIdle(parameters: p.values, routing: p.routing, flags: p.flags, espNeeded: p.espNeeded)
            first = false
        }
        for k in 0..<n { h.add(lb[k]); h.add(rb[k]) }
        i += n; b += 1
    }
    return h.entry
}

let scripts = SoundLock.scripts.filter { $0.name != "drums" }
let patches: [(String, MS26Patch)] = [("INIT", MS26Patch(initValues, []))]
    + MS26FactoryBank.makeAll().enumerated().map { k, f in ("\(k + 1) \(f.bank ?? "") / \(f.name)", MS26Patch(f.values, f.cables ?? [])) }
var lines = 0
for (name, patch) in patches where only == nil || name.hasSuffix(only!) {
    SoundLock.line("ms26/\(name)", "poly", scripts.map { play(patch, $0) }); lines += 1
}
SoundLock.done("MS26", lines, lines, since: t0)
