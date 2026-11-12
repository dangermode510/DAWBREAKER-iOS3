import Foundation
// MS26: each faceplate knob at its first / middle / last position on the INIT patch (and, when
// that hardly changes anything, on a factory patch that uses more of the panel), a C minor
// triad held for two seconds through the real voice bank, as tools/cpu/check.sh renders it.
let rate = 48_000.0, frames = 256
let l = UnsafeMutablePointer<Double>.allocate(capacity: frames), r = UnsafeMutablePointer<Double>.allocate(capacity: frames)
struct Patch {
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
func render(_ raw: [Float], _ cables: [PanelCable]) -> (KD.Shot, KD.Tone) {
    let p = Patch(raw, cables)
    let play = MS26PlayState()
    play.reset(polyphonic: true)
    play.change { $0.sampleRate = rate }
    let bank = MS26VoiceBank(maxFrames: frames)
    for n: UInt8 in [48, 51, 55] { _ = play.press(n, velocity: 100) }
    var outL: [Float] = [], outR: [Float] = []
    let blocks = KD.count / frames
    for b in 0..<blocks {
        if b == blocks * 3 / 4 { for n: UInt8 in [48, 51, 55] { _ = play.release(n) } }
        for i in 0..<frames { l[i] = 0; r[i] = 0 }
        bank.follow(play, parameters: p.values, routing: p.routing, flags: p.flags, espNeeded: p.espNeeded)
        if bank.needsRendering(initialGainOn: p.values[MS26ParamID.initialGain.rawValue] > 0.0001, flags: p.flags) {
            bank.prepareVoices(parameters: b == 0 ? p.values : nil, routing: b == 0 ? p.routing : nil, flags: p.flags, espNeeded: p.espNeeded)
            bank.render(start: 0, end: frames, panPatched: p.flags.panPatched, left: l, right: r)
        }
        for i in 0..<frames { outL.append(Float(l[i])); outR.append(Float(r[i])) }
    }
    return (KD.shot(outL, outR, skip: 0.05), KD.Tone(wobbleCents: 0, amDB: 0))
}
var initValues = [Float](repeating: 0, count: MS26ParamID.totalParameterCount)
for spec in PanelLayout.shared.knobs where initValues.indices.contains(spec.parameter) { initValues[spec.parameter] = Float(spec.defaultValue) }
initValues[MS26ParamID.masterVolume.rawValue] = 1
initValues[MS26ParamID.vco2PulseWidth.rawValue] = 0.5
initValues[MS26ParamID.mgShape.rawValue] = 0.5
initValues[MS26ParamID.espLow.rawValue] = 50
MS26ParamDefaults.applyFaceplateDefaults(to: &initValues)
initValues[MS26ParamID.soundEngineRevision.rawValue] = MS26ParamDefaults.currentSoundEngineRevision
initValues[MS26ParamID.pwShapesAllWaves.rawValue] = 1
initValues[MS26ParamID.eg1Attack.rawValue] = 0.005; initValues[MS26ParamID.eg1Decay.rawValue] = 0.3
initValues[MS26ParamID.eg1Sustain.rawValue] = 1; initValues[MS26ParamID.eg1Release.rawValue] = 0.2
let factory = MS26FactoryBank.makeAll()
let busy = factory.first { $0.name == "Clock Drift" } ?? factory[0]
var weak: [String] = []
print("== MS26")
for k in PanelLayout.shared.knobs where initValues.indices.contains(k.parameter) {
    func at(_ n: Double, _ base: [Float], _ cables: [PanelCable]) -> (KD.Shot, KD.Tone) { var v = base; v[k.parameter] = k.actual(n); return render(v, cables) }
    var full = KD.delta(at(0, initValues, []), at(1, initValues, []))
    let half = KD.delta(at(0, initValues, []), at(0.5, initValues, []))
    var ctx = ""
    if full.score < 1.5 {
        let alt = KD.delta(at(0, busy.values, busy.cables ?? []), at(1, busy.values, busy.cables ?? []))
        if alt.score > full.score { full = alt; ctx = " (on \(busy.name))" }
    }
    let flag = full.score < 1.5 ? "WEAK" : (full.score < 3 ? "low " : "    ")
    print("  \(flag) \(k.label.padding(toLength: 14, withPad: " ", startingAt: 0)) [\(k.id)] first→last: \(full.text)  | first→middle \(String(format: "%.1f", half.score))\(ctx)")
    if full.score < 3 { weak.append("MS26 \(k.label) [\(k.id)]: score \(String(format: "%.2f", full.score))  \(full.text)\(ctx)") }
}
print("\nWEAK / LOW (score under 3):")
for w in weak { print("  " + w) }
