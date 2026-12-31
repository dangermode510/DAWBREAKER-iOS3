import Foundation

// Deliberately exercise the production KitEffectProcessor and KitSynthHost, not simulated knobs.
// This inventory is the real KitSelfTest/KitInstrumentList inventory, not the entire app catalog.
// The distinct PITCHLINE and SHAPESHIFT prepared engines are intentionally kept as separate rigs.
AudioRandom.fixedSeed = 1
struct InteractionRig {
    let name: String
    let index: KitIndex
    let effect: (() -> KitEffectDSP)?
    let synth: (() -> KitSynthDSP)?
}
let rigs = KitSelfTest.allEffects.map { InteractionRig(name: $0.0, index: $0.2, effect: $0.1, synth: nil) }
    + KitInstrumentList.all.map { InteractionRig(name: $0.0, index: $0.2, effect: nil, synth: $0.1) }
let environment = ProcessInfo.processInfo.environment
let only = environment["PI_ONLY"]?.split(separator: ",").map(String.init)
let shardCount = Int(environment["PI_SHARDS"] ?? "1") ?? 0
let shard = Int(environment["PI_SHARD"] ?? "0") ?? -1
guard shardCount > 0 && shard >= 0 && shard < shardCount else {
    fatalError("PI_SHARDS must be positive and PI_SHARD must be within it")
}
let rates = [44_100.0, 48_000.0, 88_200.0, 96_000.0, 48_000.0]
let partition = [1, 31, 64, 127, 256, 511, 1024]
let maxFrames = partition.max()!
var checks = 0
var failures = 0
var registered = 0
var parameterCount = 0
var rowsTested = 0
var framesTested = 0

func check(_ ok: Bool, _ label: @autoclosure () -> String) {
    checks += 1
    if !ok {
        failures += 1
        // Continue through the inventory and retain a count even if a single rig has many errors.
        if failures <= 100 { print("FAIL " + label()) }
    }
}
func equal(_ x: Double, _ y: Double) -> Bool {
    x.isFinite && abs(x-y) <= max(1e-8, abs(y)*1e-8)
}
// Two-level covering array: every pair of distinct columns has all four low/high combinations.
// The all-low and all-high rows give LL and HH; the first differing ID bit and its inverse
// give LH and HL. Additionally include asymmetric interior values, not only endpoints.
func coveringRows(_ specs: [ParameterSpec]) -> [[Double]] {
    let n = specs.count
    var rows = [specs.map(\.defaultValue), specs.map(\.minimum), specs.map(\.maximum)]
    var bit = 1
    while bit < n {
        for invert in [false, true] {
            rows.append(specs.enumerated().map { i, s in
                ((i & bit != 0) != invert) ? s.maximum : s.minimum
            })
        }
        bit <<= 1
    }
    rows.append(specs.enumerated().map { i, s in s.denormalized(Double((i*31+23)%97)/96) })
    return rows
}

// Optional comparison of stationary output at identical absolute sample positions, without
// parameter changes. Equal-size rerender is the randomness/repeatability control.
func steadyRender(_ rig: InteractionRig, rate: Double, sizes: [Int], keyed: Bool = false, settings: [Double]? = nil, seconds: Double = 0.25) -> [Float] {
    let frames = Int(rate * seconds)
    let values = settings ?? rig.index.defaults
    let mailbox = KitMailbox(values: values)
    let clock = HostClockBox(); clock.sampleRate = rate; clock.playing = true
    let fx = rig.effect.map { KitEffectProcessor(typeID: rig.name, index: rig.index, dsp: $0(), mailbox: mailbox) }
    let synth = rig.synth.map { KitSynthHost(index: rig.index, dsp: $0(), mailbox: mailbox) }
    (fx?.dsp as? KitClockedEffect)?.transportClock = clock
    fx?.prepare(sampleRate: rate, maximumFrames: maxFrames)
    fx?.reset()
    if let dsp = fx?.dsp as? TruePhaseDSP { dsp.take(TruePhaseEQ.kernel(values, sampleRate: rate)) }
    synth?.prepare(sampleRate: rate, maximumFrames: maxFrames, clock: clock)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    let event = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
    let key = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames)
    defer { l.deallocate(); r.deallocate(); event.deallocate(); key.deallocate() }
    event[0] = .init(sampleOffset: 0, length: 3, b0: 0x90, b1: 48, b2: 100)
    var output = [Float](); output.reserveCapacity(frames*2)
    var frame = 0, blockNo = 0
    while frame < frames {
        let n = min(frames - frame, sizes[blockNo % sizes.count])
        clock.beat = Double(frame)/rate * clock.tempo/60
        for k in 0..<n {
            let t: Double = Double(frame+k)/rate
            l[k] = Float(0.12*sin(2 * .pi * 110*t) + 0.05*cos(2 * .pi * 1971*t))
            r[k] = Float(0.12*sin(2 * .pi * 173*t) + 0.04*sin(2 * .pi * 4691*t))
        }
        let block = StereoBlock(left: l, right: r, frames: n)
        if keyed {
            for k in 0..<n {
                let t = Double(frame + k) / rate
                key[k] = (t >= 0.071 && t < 0.075) || (t >= 0.171 && t < 0.175) ? 0.2 : 0
            }
            fx?.setSidechain(left: key, right: key, frames: n)
        }
        fx?.process(block)
        synth?.render(block, midi: event, midiCount: frame == 0 ? 1 : 0)
        for k in 0..<n { output.append(l[k]); output.append(r[k]) }
        frame += n; blockNo += 1
    }
    return output
}
func relativeDelta(_ a: [Float], _ b: [Float]) -> Double {
    var difference = 0.0, energy = 0.0
    for (x,y) in zip(a,b) {
        let x = Double(x), y = Double(y)
        difference += (x-y)*(x-y)
        energy += max(x*x,y*y)
    }
    return sqrt(difference / max(energy, 1e-14))
}

for (ordinal, rig) in rigs.enumerated() where ordinal % shardCount == shard && (only == nil || only!.contains(rig.name)) {
    let specs = rig.index.params.map(\.spec)
    let n = specs.count
    registered += 1
    parameterCount += n
    let distinctIDs = Set(specs.map { $0.id.rawValue }).count
    check(distinctIDs == n, "\(rig.name): repeated parameter IDs")
    for (i,s) in specs.enumerated() {
        check(rig.index.lookup(s.id.rawValue) == i, "\(rig.name): \(s.id.rawValue) does not resolve to index \(i)")
    }
    let rows = coveringRows(specs)
    let mailbox = KitMailbox(values: rig.index.defaults)
    let fx = rig.effect.map { KitEffectProcessor(typeID: rig.name, index: rig.index, dsp: $0(), mailbox: mailbox) }
    let synth = rig.synth.map { KitSynthHost(index: rig.index, dsp: $0(), mailbox: mailbox) }
    let clock = HostClockBox()
    clock.playing = true
    KitTransport.playing = true
    (fx?.dsp as? KitClockedEffect)?.transportClock = clock
    let l = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames + 2)
    let r = UnsafeMutablePointer<Float>.allocate(capacity: maxFrames + 2)
    let midi = UnsafeMutablePointer<AUv3Unit.MIDIEventBytes>.allocate(capacity: 1)
    defer { l.deallocate(); r.deallocate(); midi.deallocate() }
    var peak = 0.0
    var peakStamp = ""
    var peakRate = 48_000.0
    var peakSettings = rig.index.defaults
    var renderSettings = rig.index.defaults
    var rendered = 0
    let canary: Float = 46080
    var stamp = ""

    func handDesign(_ values: [Double], _ rate: Double) {
        if let dsp = fx?.dsp as? TruePhaseDSP {
            dsp.take(TruePhaseEQ.kernel(values, sampleRate: rate))
        }
    }

    for rate in rates {
        clock.sampleRate = rate
        clock.beat = 0
        fx?.prepare(sampleRate: rate, maximumFrames: maxFrames)
        fx?.reset()
        synth?.prepare(sampleRate: rate, maximumFrames: maxFrames, clock: clock)
        synth?.allNotesOff()
        var frame = 0
        var turn = 0
        // Keep identical signal sample coordinates while exercising odd and even callback lengths.
        // Each parameter update is followed by real audio processing, and every block has guards.
        func renderBlocks(_ count: Int) {
            for _ in 0..<count {
                let size = partition[turn % partition.count]
                turn += 1
                l[0] = canary; r[0] = canary
                l[size+1] = canary; r[size+1] = canary
                for k in 0..<size {
                    let t = Double(frame + k) / rate
                    let envelope = (Int(t*20)%7 == 0) ? 0.0 : 1.0
                    let x = envelope * (0.14*sin(2 * .pi * 110*t) + 0.06*sin(2 * .pi * 1971*t))
                    let y = envelope * (0.12*sin(2 * .pi * 173*t) + 0.05*cos(2 * .pi * 4691*t))
                    l[k+1] = Float(x); r[k+1] = Float(y)
                }
                let block = StereoBlock(left: l+1, right: r+1, frames: size)
                if let fx { fx.process(block) }
                if let synth {
                    // Every new group exercises note onset and release; the clock also runs.
                    let strike = turn%23 == 1
                    let release = turn%23 == 12
                    let note: UInt8 = 48
                    midi[0] = .init(sampleOffset: Int32(size/2), length: 3, b0: strike ? 0x90 : 0x80, b1: note, b2: 100)
                    synth.render(block, midi: midi, midiCount: strike || release ? 1 : 0)
                }
                frame += size
                rendered += size
                clock.beat = Double(frame)/rate * clock.tempo/60
                check(l[0] == canary && r[0] == canary && l[size+1] == canary && r[size+1] == canary,
                      "\(stamp): DSP wrote past \(size)-frame block")
                var finite = true
                for k in 1...size {
                    finite = finite && l[k].isFinite && r[k].isFinite
                    let localPeak = max(Double(abs(l[k])), Double(abs(r[k])))
                    if localPeak > peak { peak = localPeak; peakStamp = stamp + " size " + String(size); peakRate = rate; peakSettings = renderSettings }
                }
                check(finite, "\(stamp): nonfinite audio, block \(size)")
            }
        }
        func verifyTargets(_ wanted: [Double]) {
            let targets = mailbox.targets
            for (j,v) in wanted.enumerated() {
                check(equal(targets[j], v), "\(stamp): \(specs[j].id.rawValue) changed from expected \(v) to \(targets[j])")
            }
        }

        for (row, values) in rows.enumerated() {
            stamp = "\(rig.name) @\(Int(rate)) row \(row)"
            mailbox.publish(values)
            renderSettings = values
            handDesign(values, rate)
            renderBlocks(7)
            rowsTested += 1
            verifyTargets(values)
        }

        // Change exactly one active control at a time against a non-default, mixed baseline.
        // Verify the real mailbox targets for *all* controls after each edit and release.
        // At a second stage, set a live automation lane through the production host's parameter ID.
        var values = rows.last!
        for i in 0..<n {
            let s = specs[i]
            stamp = "\(rig.name) @\(Int(rate)) edit \(s.id.rawValue)"
            values[i] = equal(values[i], s.maximum) ? s.minimum : s.maximum
            mailbox.publish(values)
            renderSettings = values
            handDesign(values, rate)
            renderBlocks(1)
            verifyTargets(values)
            if rig.index.params[i].automatable {
                var mask = Array(repeating: false, count: n)
                mask[i] = true
                mailbox.setAutomated(mask)
                let automation = equal(values[i], s.minimum) ? s.maximum : s.minimum
                fx?.setParameter(s.id, value: automation)
                synth?.setAutomatedValue(s.id.rawValue, automation)
                renderSettings[i] = automation
                renderBlocks(1)
                var expected = values
                expected[i] = automation
                verifyTargets(expected)
                let shown = mailbox.automatedNow()
                check(equal(shown[i], automation), "\(stamp): automation readout mismatch")
                for j in 0..<n where j != i {
                    check(shown[j].isNaN, "\(stamp): unintended automated readout for \(specs[j].id.rawValue)")
                }
                mailbox.setAutomated(Array(repeating: false, count: n))
                renderSettings = values
                renderBlocks(1)
                verifyTargets(values)
            }
        }
        // Return to saved defaults before the next prepare, and repeat at another rate.
        stamp = "\(rig.name) @\(Int(rate)) reset"
        mailbox.publish(rig.index.defaults)
        renderSettings = rig.index.defaults
        handDesign(rig.index.defaults, rate)
        renderBlocks(7)
        verifyTargets(rig.index.defaults)
        check(fx == nil || fx!.latencySamples >= 0, "\(stamp): negative latency")
    }
    framesTested += rendered
    print("R INTERACTION \(rig.name): \(n) controls, \(rows.count) covering rows/rate, \(rendered) stereo frames, peak \(peak)")
    if environment["PI_STEADY"] == "1" {
        for rate in rates.dropLast() {
            let a = steadyRender(rig, rate: rate, sizes: [256])
            let b = steadyRender(rig, rate: rate, sizes: [256])
            let c = steadyRender(rig, rate: rate, sizes: partition)
            let finite = a.allSatisfy(\.isFinite) && b.allSatisfy(\.isFinite) && c.allSatisfy(\.isFinite)
            check(finite, "\(rig.name) @\(Int(rate)): steady render nonfinite")
            let repeated = relativeDelta(a,b)
            let variation = relativeDelta(a,c)
            if ["DETONATOR", "IMPACT", "CHAMBER"].contains(rig.name) {
                check(repeated <= 1e-6 && variation <= 1e-3,
                      "\(rig.name) @\(Int(rate)): buffer size changes deterministic stationary output (\(variation))")
            }
            if rig.name == "DETONATOR" {
                let fixedKey = steadyRender(rig, rate: rate, sizes: [256], keyed: true)
                let mixedKey = steadyRender(rig, rate: rate, sizes: partition, keyed: true)
                let keyDelta = relativeDelta(fixedKey, mixedKey)
                check(keyDelta <= 1e-3, "DETONATOR @\(Int(rate)) keyed buffer parity: \(keyDelta)")
                print("KEY PARTITION DETONATOR @\(Int(rate)): relative RMS \(keyDelta)")
            }
            if repeated > 1e-6 {
                print("REVIEW \(rig.name) @\(Int(rate)): baseline not repeatable (\(repeated)); partition comparison unclassified")
            } else if variation > 1e-3 {
                print("REVIEW \(rig.name) @\(Int(rate)): partition-sensitive output (relative RMS \(variation))")
            } else {
                print("PARTITION \(rig.name) @\(Int(rate)): stationary relative RMS \(variation), original repeat \(repeated)")
            }
        }
    }
    if peak > 32 {
        print("REVIEW \(rig.name): peak above +30 dBFS at \(peakStamp); extreme controls may intentionally amplify, inspect separately")
        // Reproduce the exact captured settings on a fresh processor for a longer run; this
        // distinguishes persistent high gain from a transient during the parameter sweep.
        // Compare with user-accessible gain stages neutralized, not a hidden output clamp.
        var neutral = peakSettings
        var changed = [String]()
        var details = [String]()
        for (j, spec) in specs.enumerated() {
            let id = spec.id.rawValue
            let isGainControl: Bool
            switch rig.name {
            case "TRUEPHASE EQ":
                isGainControl = id == "truephase.output" || (id.hasPrefix("truephase.gain") && id != "truephase.gain1" && id != "truephase.gain8")
            case "PLATINUM SYNTH":
                isGainControl = id.hasPrefix("pt.fx.") && id.hasSuffix(".on") || id == "pt.master"
            case "DETONATOR":
                isGainControl = ["det.drivemax", "det.output", "det.resonance"].contains(id)
            case "SUPER SAMPLER":
                isGainControl = ["ss.input", "ss.output", "ss.pre.res", "ss.post.res", "ss.drv.drive", "ss.match", "ss.drv.comp"].contains(id)
            case "SHAPESHIFT", "SHAPESHIFT MIX":
                isGainControl = ["shape.input", "shape.output", "shape.lead", "shape.double"].contains(id) || (id.hasPrefix("shape.h") && id.hasSuffix(".level"))
            default:
                isGainControl = false
            }
            if isGainControl {
                details.append("\(id)=\(peakSettings[j])")
                let target: Double = id.hasPrefix("pt.fx.") && id.hasSuffix(".on") ? 0 : (id.hasSuffix(".comp") || id.hasSuffix(".match") ? 0 : spec.clamped(0))
                if target != neutral[j] {
                    neutral[j] = target
                    changed.append(id)
                }
            }
            if rig.name == "PLATINUM SYNTH" && id.hasPrefix("pt.fx.") && id.hasSuffix(".type") {
                details.append("\(id)=\(peakSettings[j])")
            }
        }
        let captured = steadyRender(rig, rate: peakRate, sizes: [256], settings: peakSettings, seconds: 1)
        let reduced = steadyRender(rig, rate: peakRate, sizes: [256], settings: neutral, seconds: 1)
        let a = captured.map { abs($0) }.max() ?? 0, b = reduced.map { abs($0) }.max() ?? 0
        check(captured.allSatisfy(\.isFinite) && reduced.allSatisfy(\.isFinite), "\(rig.name): sustained extreme setting nonfinite")
        print("PEAK CONTEXT \(rig.name) fresh \(a), neutral \(b), adjusted \(changed.joined(separator: ",")), values \(details.joined(separator: ","))")
    }
}
check(registered > 0, "no matching interaction rigs")
print("R PLUGIN INTERACTION: \(registered) rigs, \(parameterCount) parameter entries (incl prepared variants), \(rowsTested) covering rows, \(framesTested) stereo frames, \(checks) checks, \(failures) failed")
exit(failures == 0 ? 0 : 1)
