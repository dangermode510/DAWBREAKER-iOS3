// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

var failures = 0
var checks = 0
func check(_ condition: Bool, _ text: String) {
    checks += 1
    if !condition { failures += 1 }
    print((condition ? "PASS " : "FAIL ") + text)
}
let rate = 48_000.0, block = 256
func sine(_ hz: Double, _ amplitude: Float) -> (Int) -> Float {
    { i in amplitude * Float(sin(2 * Double.pi * hz * Double(i) / rate)) }
}
func rms(_ x: [Float], _ a: Int = 36_000, _ b: Int = 48_000) -> Double {
    let s = x[a..<b].reduce(0.0) { $0 + Double($1) * Double($1) }
    return sqrt(s / Double(b-a))
}
func render(_ d: ProcessorDescriptor, _ params: [ParameterID: Double] = [:], program: (Int) -> Float,
            key: ((Int) -> Float)? = nil, anti: Bool = false,
            mode: SilenceModule.Response = .gate, ratio: Float = 2) -> ([Float], ModuleTelemetry) {
    let p = d.make()
    p.prepare(sampleRate: rate, maximumFrames: block)
    for (id, v) in params { p.setParameter(id, value: v) }
    if let gate = p as? SilenceModule { gate.response = mode; gate.expansionRatio = ratio }
    p.reset()
    let l = SampleBuffer(capacity: block), r = SampleBuffer(capacity: block)
    let kl = SampleBuffer(capacity: block), kr = SampleBuffer(capacity: block)
    var out = [Float]()
    for offset in stride(from: 0, to: 48_000, by: block) {
        let n = min(block, 48_000-offset)
        for i in 0..<n {
            l.pointer[i] = program(offset+i); r.pointer[i] = l.pointer[i]
            kl.pointer[i] = key?(offset+i) ?? 0; kr.pointer[i] = kl.pointer[i] * (anti ? -1 : 1)
        }
        if key != nil { (p as? SidechainReceiver)?.setSidechain(left: kl.pointer, right: kr.pointer, frames: n) }
        p.process(StereoBlock(left: l.pointer, right: r.pointer, frames: n))
        for i in 0..<n { out.append(l.pointer[i]) }
    }
    var telemetry = ModuleTelemetry(); p.publishTelemetry(into: &telemetry)
    return (out, telemetry)
}
let quiet: (Int) -> Float = { _ in 0 }
let loud = sine(110, 0.85)
let program = sine(440, 0.08)
let comp = PressModule.descriptor
let compProgram = sine(440, 0.025)
let compSelf = render(comp, program: compProgram).0
let compQuiet = render(comp, program: compProgram, key: quiet).0
let compLoud = render(comp, program: compProgram, key: loud, anti: true).0
check(rms(compLoud) < rms(compQuiet) * 0.65, "COMPRESSOR uses external RMS (including anti-phase stereo)")
check(abs(rms(compSelf) - rms(compQuiet)) < 0.00001, "quiet source leaves quiet program transparent")
let gate = SilenceModule.descriptor
let gateSettings: [ParameterID: Double] = ["silence.threshold": -24, "silence.range": -48, "silence.attack": 1, "silence.hold": 1, "silence.release": 5]
for mode in [SilenceModule.Response.gate, .duck, .downward, .upward] {
    let q = render(gate, gateSettings, program: program, key: quiet, mode: mode).0
    let k = render(gate, gateSettings, program: program, key: loud, mode: mode).0
    let ratio = rms(k) / max(1e-12, rms(q))
    check(mode == .duck ? ratio < 0.1 : mode == .upward ? ratio > 2 : ratio > 10,
          "Gate / Expander response \\(mode) key-on / off RMS ratio \\(ratio)")
}
let sibil = SibilModule.descriptor
let sibilSettings: [ParameterID: Double] = ["sibil.frequency": 6500, "sibil.threshold": -30, "sibil.range": 12]
let lowKey = render(sibil, sibilSettings, program: program, key: sine(110, 0.8)).0
let highKey = render(sibil, sibilSettings, program: program, key: sine(6500, 0.8)).0
check(rms(highKey) < rms(lowKey) * 0.6, "DE-ESSER detects external sibilance, not low-frequency key")
let tr = TransientModule.descriptor
let trSettings: [ParameterID: Double] = ["transient.attack": 100]
let noHit = render(tr, trSettings, program: program, key: quiet).0
let hit = render(tr, trSettings, program: program, key: { i in i >= 24_000 && i < 25_000 ? 0.85 : 0 }).0
check(rms(hit, 24_000, 24_500) > rms(noHit, 24_000, 24_500) * 1.5, "ENVELOPER boosts program on external transient")
for d in [AutoWahModule.descriptor, EnvFilterModule.descriptor] {
    let a = render(d, program: program, key: quiet)
    let b = render(d, program: program, key: loud, anti: true)
    check(a.1.readout < 0.01 && b.1.readout > 0.1, "\\(d.displayName) opens envelope even with cancelling stereo key")
    check(abs(rms(a.0) - rms(b.0)) > 0.001, "\\(d.displayName) external source changes destination sound")
}
let fc = FilterCModule.descriptor
let fcSettings: [ParameterID: Double] = ["fc.cutoff": 300, "fc.env": 10, "fc.drive": 0, "fc.res": 0]
let c0 = render(fc, fcSettings, program: sine(1800, 0.1), key: quiet).0
let c1 = render(fc, fcSettings, program: sine(1800, 0.1), key: loud).0
check(rms(c1) > rms(c0) * 2, "FILTER C envelope changes destination cutoff")
for (d, settings) in [(FilterMModule.descriptor, ["fm2.cutoff":300.0, "fm2.contour":10, "fm2.drive":0, "fm2.emphasis":0]),
                      (FilterRModule.descriptor, ["fr.cutoff":300.0, "fr.env":10, "fr.res":0])] {
    let p: [ParameterID:Double] = Dictionary(uniqueKeysWithValues: settings.map { (ParameterID($0.key), $0.value) })
    let low = render(d, p, program: sine(1800, 0.1), key: quiet).0
    let high = render(d, p, program: sine(1800, 0.1), key: loud).0
    check(rms(high) > rms(low)*2, "\(d.displayName) external envelope changes cutoff")
}
let w0 = render(WahModule.descriptor, ["wah.auto":1], program: program, key: quiet)
let w1 = render(WahModule.descriptor, ["wah.auto":1], program: program, key: loud)
check(w0.1.readout < 0.01 && w1.1.readout > 0.1, "WAH automatic pedal follows external key")
// Every loadable 500-series reverb uses the real shared return with an external
// detector. A connected silent key is exactly the neutral wet path even though
// the program is loud. A loud stereo anti-phase key must reduce the wet return.
AudioRandom.fixedSeed = 0xBB0
let verbProgram: (Int) -> Float = { 0.35 * sinf(Float($0) * 0.023) + 0.15 * sinf(Float($0) * 0.487) }
let reverbs = EffectCatalog.loadable.filter { $0.category == .reverb }
check(reverbs.count == 14, "all offered and legacy 500-series reverb descriptors covered")
for d in reverbs {
    let receiver = d.make() as? SidechainReceiver
    check(receiver?.acceptsSidechain == true, "\(d.displayName) advertises the actual external key")
    func spec(_ suffix: String) -> ParameterID { d.parameters.first { $0.id.rawValue.hasSuffix("." + suffix) }!.id }
    let depth = spec("reverbDuck"), threshold = spec("reverbThreshold"), release = spec("reverbRelease")
    let settings: [ParameterID: Double] = [depth: 24, threshold: -36, release: 100]
    let neutral = render(d, [depth: 0], program: verbProgram).0
    let off = render(d, settings, program: verbProgram, key: quiet).0
    let on = render(d, settings, program: verbProgram, key: { _ in 0.8 }, anti: true).0
    let selfKey = render(d, settings, program: verbProgram).0
    let difference = zip(on.dropFirst(24_000),off.dropFirst(24_000)).reduce(Float(0)) { max($0,abs($1.0-$1.1)) }
    let internalDiff = zip(selfKey.dropFirst(24_000),off.dropFirst(24_000)).reduce(Float(0)) { max($0,abs($1.0-$1.1)) }
    check(off == neutral && off.allSatisfy(\.isFinite), "\(d.displayName) connected silent key prevents internal duck, neutral return bit parity")
    check(difference > 1e-6 && on.allSatisfy(\.isFinite), "\(d.displayName) loud opposed stereo external key ducks real wet signal")
    check(internalDiff > 1e-6, "\(d.displayName) no key preserves internal program duck")
}
var key = ExternalDetectorKey()
let a = SampleBuffer(capacity: 3), b = SampleBuffer(capacity: 3)
a.pointer[0] = 0.5; b.pointer[0] = -0.5
key.set(left: a.pointer, right: b.pointer, frames: 1)
check(key.peak(0, 0, 0) == 0.5 && key.peak(1, 1, 1) == 0, "short connected key is silence, not program")
key.clear()
check(key.peak(1, -0.3, 0.2) == 0.3, "unconnected detector takes program")
for delay in [0, 1, 3] {
    let line = SidechainKeyLine(delay: delay, maximumFrames: 3)
    for i in 0..<3 { a.pointer[i] = Float(i + 1); b.pointer[i] = Float(-i - 1) }
    let n = line.run(a.pointer, b.pointer, frames: 3, serial: 1)
    let actual = (0..<n).map { line.left.pointer[$0] }
    check(actual == (0..<3).map { $0 >= delay ? Float($0 - delay + 1) : 0 }, "Sidechain PDC delay \\(delay) exact first block")
    _ = line.run(a.pointer, b.pointer, frames: 3, serial: 1)
    check((0..<n).map { line.left.pointer[$0] } == actual, "sidechain tap serial does not advance twice")
}
let resetLine = SidechainKeyLine(delay: 3, maximumFrames: 3)
for i in 0..<3 { a.pointer[i] = 1; b.pointer[i] = -1 }
_ = resetLine.run(a.pointer, b.pointer, frames: 3, serial: 1)
resetLine.reset()
for i in 0..<3 { a.pointer[i] = 0; b.pointer[i] = 0 }
// Use the same serial intentionally; reset must invalidate serial and sample history.
_ = resetLine.run(a.pointer, b.pointer, frames: 3, serial: 1)
check((0..<3).allSatisfy { resetLine.left.pointer[$0] == 0 && resetLine.right.pointer[$0] == 0 },
      "disconnected/bypassed nested key line cannot replay previous key")
check(SidechainOrder.lateTracks(deps: [[1], [0], [1]], excluded: [false, false, false]) == [0,1,2],
      "routing cycle broken deterministically")
print("sidechain modules: \\(checks - failures)/\\(checks) passed")
exit(failures == 0 ? 0 : 1)
