#!/bin/sh
# CPU of every built-in effect on Linux (no Xcode): compiles the 500-series modules
# (Catalog/Modules, Catalog/EffectCatalog.swift), IR ROOM / RESTORE's convolver
# (Engine/FFTConvolver.swift, with tools/cpu/vdsp_shim.swift standing in for Accelerate), PRISM EQ
# and DOWNSHIFT, then times each on noise: percent of one core at 48 kHz, 256-frame blocks.
# Usage: SWIFTC=path/to/swiftc tools/cpu/check.sh   (fails when anything is over 2 %)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let l = NSLock()
    func lock() { l.lock() }
    func unlock() { l.unlock() }
    func tryLock() -> Bool { l.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { l.lock(); defer { l.unlock() }; return try body() }
}
final class HostClockBox {
    var tempo: Double = 120
    var beat: Double = 0
    var playing = false
    var beatsPerBar: Double = 4
    var sampleRate: Double = 48000
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
SWIFT
# Accelerate is not on Linux: the shim provides the calls; drop the imports.
sed 's/^import Accelerate$//' "$app/Engine/FFTConvolver.swift" > "$work/FFTConvolver.swift"
sed 's/^import Accelerate$//' "$app/Catalog/Modules/SpectralModules.swift" > "$work/SpectralModules.swift"
# The rack slot (with its sleep) and the buffers it uses, lifted from the engine.
{ echo "import Foundation"; awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$app/Engine/RealtimeLock.swift"
  awk '/^final class RenderScratch/,/^}/; /^final class SlotNode/,/^}/' "$app/Engine/AudioGraph.swift"
  echo "final class AUv3Unit { struct MIDIEventBytes { var sampleOffset: Int32 = 0; var length = 0; var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0; var port: UInt8 = 0 } }"; } > "$work/slot.swift"
# MusicalKey (TUNE's key), lifted from the project model.
{ echo "import Foundation"; awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"; } > "$work/key.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let only = ProcessInfo.processInfo.environment["CPU_ONLY"]
var over: [String] = []
// The convolver (IR ROOM) is exact: the zero-latency output equals the direct convolution.
do {
    var ir = [Float](repeating: 0, count: 3000)
    var seed: UInt32 = 7
    for i in ir.indices { seed = seed &* 1_664_525 &+ 1_013_904_223; ir[i] = Float(Int32(bitPattern: seed)) / Float(Int32.max) * expf(-Float(i) / 600) }
    let n = 6000
    var x = [Float](repeating: 0, count: n)
    for i in x.indices { seed = seed &* 1_664_525 &+ 1_013_904_223; x[i] = Float(Int32(bitPattern: seed)) / Float(Int32.max) }
    let conv = ZeroLatencyConvolver()
    conv.load(impulse: ir, maximumFrames: 256)
    var y = [Float](repeating: 0, count: n)
    x.withUnsafeBufferPointer { xp in y.withUnsafeMutableBufferPointer { yp in
        var d = 0
        while d < n { let m = min(200, n - d); conv.process(xp.baseAddress! + d, yp.baseAddress! + d, count: m); d += m }
    } }
    var worst: Float = 0
    for i in stride(from: 0, to: n, by: 7) {
        var s: Float = 0
        for k in 0..<min(ir.count, i + 1) { s += ir[k] * x[i - k] }
        worst = max(worst, abs(s - y[i]))
    }
    print(String(format: "R CPU: IR ROOM convolver matches direct convolution (worst error %.2e)", worst))
    if worst > 1e-3 { over.append("IR ROOM convolver wrong") }
}
print("CPU (% of one core, 48 kHz, 256-frame blocks, noise in):")
func report(_ name: String, _ pct: Double) {
    print(name.padding(toLength: 16, withPad: " ", startingAt: 0) + String(format: "%7.3f %%", pct))
    if pct > 2 { over.append(name) }
}
for d in EffectCatalog.loadable where only == nil || only == d.displayName {
    report(d.displayName, EffectBench.percent(d.make))
}
// TUNE's low-latency path (LATENCY LOW, or AUTO while monitoring with Low Latency Mode).
if only == nil || only == "TUNE" { report("TUNE (LOW)", EffectBench.percent({ TuneModule(descriptor: TuneModule.descriptor) }, setup: { ($0 as? TuneModule)?.latencyChoice = 1 })) }
if only == nil || only == "PRISM EQ" { report("PRISM EQ", EffectBench.percent({ PrismEQProcessor() })) }
if only == nil || only == "DOWNSHIFT" { report("DOWNSHIFT", EffectBench.percent({ DownshiftProcessor() })) }
if only == nil || only == "THOUSAND" { thousand() }
if !over.isEmpty { print("OVER 2 %: " + over.joined(separator: ", ")) }
let failed = !over.isEmpty
if failed { exit(1) }

/// 1,000 tracks with a plug-in each, through the real rack slot (`SlotNode`, with its sleep): 100
/// tracks play noise, 900 are silent. After five seconds (past the sleep wait: two seconds,
/// plus ECHO's longest delay) the silent ones cost only their silence check. Times the
/// plug-ins' share of one core.
func thousand() {
    let kinds = ["danger.sculpt", "danger.press", "danger.glue", "danger.desk", "danger.heat", "danger.echo", "danger.trim", "danger.field"]
    let frames = EffectBench.frames, rate = EffectBench.rate
    var slots: [SlotNode] = []
    for k in 0..<1000 {
        let d = EffectCatalog.descriptor(for: kinds[k % kinds.count])!
        let p = d.make()
        p.prepare(sampleRate: rate, maximumFrames: frames)
        let s = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: frames)
        s.configureSmoothing(sampleRate: rate)
        slots.append(s)
    }
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    var rng: UInt32 = 1
    func block(_ timed: Bool) -> UInt64 {
        var spent: UInt64 = 0
        for (k, s) in slots.enumerated() {
            let playing = k % 10 == 0
            for i in 0..<frames {
                if playing { rng = rng &* 1_664_525 &+ 1_013_904_223; l[i] = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.2; r[i] = l[i] }
                else { l[i] = 0; r[i] = 0 }
            }
            let t0 = timed ? DispatchTime.now().uptimeNanoseconds : 0
            s.process(StereoBlock(left: l, right: r, frames: frames))
            if timed { spent += DispatchTime.now().uptimeNanoseconds - t0 }
        }
        return spent
    }
    for _ in 0..<Int(5 * rate) / frames { _ = block(false) }
    let blocks = Int(2 * rate) / frames
    var spent: UInt64 = 0
    for _ in 0..<blocks { spent += block(true) }
    let pct = Double(spent) / 1e9 / (Double(blocks * frames) / rate) * 100
    let asleep = slots.filter(\.isAsleep).count
    // The silent ones alone: the same 900 slots, timed with nothing playing.
    var quietSpent: UInt64 = 0
    for _ in 0..<blocks {
        for (k, s) in slots.enumerated() where k % 10 != 0 {
            for i in 0..<frames { l[i] = 0; r[i] = 0 }
            let t0 = DispatchTime.now().uptimeNanoseconds
            s.process(StereoBlock(left: l, right: r, frames: frames))
            quietSpent += DispatchTime.now().uptimeNanoseconds - t0
        }
    }
    let quietPct = Double(quietSpent) / 1e9 / (Double(blocks * frames) / rate) * 100
    print(String(format: "1,000 plug-ins on 1,000 tracks (100 playing, %d asleep): %.2f %% of one core in all; the 900 asleep %.3f %% (%.4f %% each)",
                 asleep, pct, quietPct, quietPct / 900))
    if asleep != 900 { over.append("THOUSAND: \(asleep) of 900 silent plug-ins asleep") }
    lateEcho()
}

/// Sleep never cuts a late echo: ECHO at its longest time (2 s), one click in, then silence.
/// The slot must still be awake when the echo comes out, and the echo must be heard.
func lateEcho() {
    let frames = EffectBench.frames, rate = EffectBench.rate
    let d = EffectCatalog.descriptor(for: "danger.echo")!
    let p = d.make()
    p.prepare(sampleRate: rate, maximumFrames: frames)
    p.setParameter(ParameterID("echo.time"), value: 2000)
    p.setParameter(ParameterID("echo.feedback"), value: 0)
    p.setParameter(ParameterID("echo.mix"), value: 100)
    let s = SlotNode(instanceID: UUID(), processor: p, correlated: d.dryWetIsCorrelated, maximumFrames: frames)
    s.configureSmoothing(sampleRate: rate)
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    // Settle the smoothed delay time on silence first, then one click.
    for _ in 0..<Int(0.5 * rate) / frames { for i in 0..<frames { l[i] = 0; r[i] = 0 }; s.process(StereoBlock(left: l, right: r, frames: frames)) }
    var heard: Float = 0
    for b in 0..<Int(3 * rate) / frames {
        for i in 0..<frames { l[i] = 0; r[i] = 0 }
        if b == 0 { l[0] = 1; r[0] = 1 }
        s.process(StereoBlock(left: l, right: r, frames: frames))
        if b > 0 { for i in 0..<frames { heard = max(heard, abs(l[i])) } }
    }
    print(String(format: "R CPU: a 2-second echo after the sleep wait is still heard (peak %.3f)", heard))
    if heard < 0.05 { over.append("LATE ECHO: sleep cut a 2-second echo (peak \(heard))") }
}
SWIFT
"$swiftc" -O -wmo -swift-version 5 -module-name CPUCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$here/bench.swift" "$here/vdsp_shim.swift" "$work/FFTConvolver.swift" "$work/SpectralModules.swift" "$work/key.swift" "$work/slot.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" "$app/Engine/VectorOps.swift" \
    "$app/Engine/Telemetry.swift" "$app/Model/Scales.swift" "$app/Catalog/Modules/ModuleBase.swift" \
    "$app/Catalog/Modules/ApprovedModules.swift" "$app/Catalog/Modules/DynamicsModules.swift" "$app/Catalog/Modules/PitchModules.swift" "$app/Engine/PitchCorrection.swift" \
    "$app/Catalog/Modules/TimeModules.swift" "$app/Catalog/Modules/ToneModules.swift" "$app/Catalog/Modules/VisualModules.swift" "$app/Catalog/Modules/FXKit.swift" "$app/Catalog/Modules/FXKit2.swift" "$app/Catalog/Modules/FXAmps.swift" "$app/Catalog/Modules/FXDelay.swift" "$app/Catalog/Modules/FXDrive.swift" "$app/Catalog/Modules/FXFilters.swift" "$app/Catalog/Modules/FXModulation.swift" "$app/Catalog/Modules/FXModulation2.swift" "$app/Catalog/Modules/FXReverb.swift" "$app/Catalog/Modules/FXStrips.swift" "$app/Catalog/Modules/ModuleClock.swift" "$app/Catalog/Modules/ParameterDisplay.swift" \
    "$app/Catalog/EffectCatalog.swift" "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" \
    "$app/Engine/DownshiftDSP.swift"
if [ -n "$CPU_KEEP" ]; then cp "$work/check" "$CPU_KEEP"; fi
status=0
"$work/check" || status=1

# Console E and Red Clip (their own types clash with the modules', so a second program). Red
# Clip's atomics run through tools/cpu/atomics_shim.swift; only its DSP files are taken.
rc="$app/Stock/RedClip"
for f in RCSharedMemory RCClipDSP RCSongOverview; do sed 's/^import Atomics$/import Foundation/' "$rc/$f.swift" > "$work/$f.swift"; done
{ echo "import Foundation"; awk '/^final class ClipClockState/,/^}/' "$rc/RCClipClock.swift"
  awk '/^final class WaveFeed/,/^}/' "$rc/RCWaveScreen.swift"; awk '/^struct WaveTicks/,/^}/' "$rc/RCWaveScreen.swift"; } > "$work/rcextra.swift"
mkdir -p "$work/stockmain"; cat > "$work/stockmain/main.swift" <<'SWIFT'
import Foundation
let rate = 48_000.0, frames = 256
let only = ProcessInfo.processInfo.environment["CPU_ONLY"]
var over: [String] = []
/// Percent of one core `run` takes per 256-frame block of noise (best of three 4 s runs).
func percent(_ make: () -> (UnsafeMutablePointer<Float>, UnsafeMutablePointer<Float>) -> Void) -> Double {
    let l = UnsafeMutablePointer<Float>.allocate(capacity: frames), r = UnsafeMutablePointer<Float>.allocate(capacity: frames)
    var rng: UInt32 = 1
    var best = Double.infinity
    for _ in 0..<3 {
        let run = make()
        var spent: UInt64 = 0
        let blocks = Int(4 * rate) / frames
        for b in 0..<(blocks + 100) {
            for i in 0..<frames {
                rng = rng &* 1_664_525 &+ 1_013_904_223
                l[i] = Float(Int32(bitPattern: rng)) / Float(Int32.max) * 0.3; r[i] = l[i] * 0.8
            }
            let t0 = DispatchTime.now().uptimeNanoseconds
            run(l, r)
            if b >= 100 { spent += DispatchTime.now().uptimeNanoseconds - t0 }
        }
        best = min(best, Double(spent) / 1e9 / (Double(blocks * frames) / rate) * 100)
    }
    return best
}
func report(_ name: String, _ pct: Double) {
    print(name.padding(toLength: 16, withPad: " ", startingAt: 0) + String(format: "%7.3f %%", pct))
    if pct > 2 { over.append(name) }
}
if only == nil || only == "CONSOLE E" {
    report("CONSOLE E", percent {
        let dsp = ChannelStripDSP(sampleRate: rate)
        dsp.prepare(sampleRate: rate); dsp.reset()
        // Every section working: filters, compressor, gate, four EQ bands, width.
        let set: [(StripParameter, Float)] = [(.hpf, 80), (.lpf, 16000), (.compThreshold, -10), (.compRatio, 4), (.gateThreshold, -20),
            (.gateRange, 20), (.hfGain, 3), (.hmfGain, -2), (.lmfGain, 2), (.lfGain, 3), (.analog, 1), (.width, 1.2), (.micGain, 6)]
        for (p, v) in set { dsp.setParameter(p, value: v) }
        return { l, r in for i in 0..<frames { let o = dsp.process(left: l[i], right: r[i]); l[i] = o.0; r[i] = o.1 }; dsp.resetMeters() }
    })
}
for os in 0...2 where only == nil || only == "RED CLIP" {
    report("RED CLIP \(1 << os)x", percent {
        let shared = SharedState()
        shared[.oversampling] = Float(os)
        shared[.driveDB] = 6
        let dsp = ClipDSP(sampleRate: rate, shared: shared)
        dsp.songTime = -1; dsp.timelineFrame = -1
        return { l, r in dsp.process(inL: UnsafePointer(l), inR: UnsafePointer(r), outL: l, outR: r, frames: frames, gliding: 0) }
    })
}
if !over.isEmpty { print("OVER 2 %: " + over.joined(separator: ", ")) }
exit(over.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -wmo -swift-version 5 -module-name StockCPU -o "$work/stock" "$work/stockmain/main.swift" "$here/atomics_shim.swift" \
    "$work/RCSharedMemory.swift" "$work/RCClipDSP.swift" "$work/RCSongOverview.swift" "$work/rcextra.swift" \
    "$app/Stock/ConsoleE/CEChannelStripDSP.swift" "$app/Stock/ConsoleE/CEConsoleParameters.swift"
"$work/stock" || status=1

# MS26: the real voice bank (Stock/MS26/MSMS26VoiceBank.swift + MSMS26DSP.swift) in POLY playing an
# 8-note chord (6 voices; 2 notes stolen) for the INIT patch and the heaviest factory pads (every
# factory patch uses cords), 256-frame blocks as the plug-in renders them. Plus: a chord struck
# over the last chord's release tails fades every tail out (none cut off in one sample).
M="$app/Stock/MS26"
mkdir -p "$work/ms26"
sed 's/guard let url = MS26Resources.layoutURL,/guard let url = Optional(URL(fileURLWithPath: "MS26Layout.json")),/' "$M/MSPanelModel.swift" > "$work/ms26/panel.swift"
{ echo "import Foundation"; awk '/^struct MS26SequencerSnapshot/{p=1} /^final class PresetStore/{exit} p{print}' "$M/MSPresetSystem.swift" | grep -v "UTType"; } > "$work/ms26/presets.swift"
sed 's/^import os$/import Foundation/' "$M/MSMS26VoiceBank.swift" > "$work/ms26/MSMS26VoiceBank.swift"
cat > "$work/ms26/lock.swift" <<'SWIFT'
import Foundation
final class MS26UnfairLock { private let l = NSLock(); func lock() { l.lock() }; func unlock() { l.unlock() }; func tryLock() -> Bool { l.try() } }
SWIFT
cat > "$work/ms26/main.swift" <<'SWIFT'
import Foundation
let rate = 48_000.0, frames = 256
let l = UnsafeMutablePointer<Double>.allocate(capacity: frames), r = UnsafeMutablePointer<Double>.allocate(capacity: frames)
let chord: [UInt8] = [48, 52, 55, 59, 60, 64, 67, 71]

/// A patch as the engine installs it (AudioEngineHost.applyPresetValues / renderFrames).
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

/// One block as AudioEngineHost.renderFrames runs it.
func render(_ bank: MS26VoiceBank, _ play: MS26PlayState, _ p: Patch, first: Bool, frames: Int = frames) {
    for i in 0..<frames { l[i] = 0; r[i] = 0 }
    bank.follow(play, parameters: p.values, routing: p.routing, flags: p.flags, espNeeded: p.espNeeded)
    guard bank.needsRendering(initialGainOn: p.values[MS26ParamID.initialGain.rawValue] > 0.0001, flags: p.flags) else { return }
    bank.prepareVoices(parameters: first ? p.values : nil, routing: first ? p.routing : nil, flags: p.flags, espNeeded: p.espNeeded)
    bank.render(start: 0, end: frames, panPatched: p.flags.panPatched, left: l, right: r)
}

func makeBank() -> (MS26VoiceBank, MS26PlayState) {
    let play = MS26PlayState()
    play.reset(polyphonic: true)
    play.change { $0.sampleRate = rate }
    return (MS26VoiceBank(maxFrames: frames), play)
}

/// Percent of one core: the chord held for 3 s (best of three runs).
func percent(_ p: Patch) -> Double {
    var best = Double.infinity, energy = 0.0
    for _ in 0..<3 {
        let (bank, play) = makeBank()
        for n in chord { play.press(n, velocity: 100) }
        var spent: UInt64 = 0
        let blocks = Int(3 * rate) / frames
        for b in 0..<blocks {
            let t0 = DispatchTime.now().uptimeNanoseconds
            render(bank, play, p, first: b == 0)
            spent += DispatchTime.now().uptimeNanoseconds - t0
            for i in 0..<frames { energy += l[i] * l[i] }
        }
        best = min(best, Double(spent) / 1e9 / 3 * 100)
    }
    if energy < 1 { print("FAIL MS26 bench made no sound"); exit(1) }
    return best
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

var failed = false
// Chord over release tails: all six tails fade (no voice cut off in one sample).
do {
    let factory = MS26FactoryBank.makeAll()
    let pad = Patch(factory.first { $0.name == "Silk Chords" }!.values, factory.first { $0.name == "Silk Chords" }!.cables ?? [])
    let (bank, play) = makeBank()
    for n in chord { play.press(n, velocity: 100) }
    render(bank, play, pad, first: true, frames: 32)      // 8 notes, 6 voices: 2 stolen before a sample was heard
    let stolenFadesAtStart = bank.fadesActive
    for _ in 0..<40 { render(bank, play, pad, first: false) }
    for n in chord { play.release(n) }
    render(bank, play, pad, first: false)
    for n in chord { play.press(n &+ 2, velocity: 100) }
    render(bank, play, pad, first: false, frames: 32)     // the fades last 4 ms: look mid-fade
    let tails = bank.fadesActive
    let ok = tails == MS26VoiceBank.polyphony
    print("R MS26 STEAL FADES: \(ok ? "pass" : "FAIL") (\(tails) of \(MS26VoiceBank.polyphony) release tails fading; \(stolenFadesAtStart) fades left from unheard stolen notes)")
    if !ok || stolenFadesAtStart != 0 { failed = true }
}
print("MS26 (% of one core, 8-note chord in POLY, 48 kHz, 256-frame blocks):")
var cases: [(String, Patch)] = [("INIT", Patch(initValues, []))]
let factory = MS26FactoryBank.makeAll()
let heavy = ProcessInfo.processInfo.environment["MS26_PRESETS"].map { $0.components(separatedBy: ",") } ?? ["Silk Chords", "Choir Glow", "Clock Drift"]
for name in heavy { if let f = factory.first(where: { $0.name == name }) { cases.append((name, Patch(f.values, f.cables ?? []))) } }
for (name, patch) in cases {
    let pct = percent(patch)
    print(("MS26 " + name).padding(toLength: 22, withPad: " ", startingAt: 0) + String(format: "%7.3f %%", pct))
    if pct > 2 { failed = true }
}
exit(failed ? 1 : 0)
SWIFT
cp "$app/Resources/MS26/MS26Layout.json" "$work/ms26/"
"$swiftc" -O -wmo -swift-version 5 -module-name MS26CPU -o "$work/ms26cpu" "$work/ms26/main.swift" "$work/ms26/panel.swift" \
    "$work/ms26/presets.swift" "$work/ms26/lock.swift" "$work/ms26/MSMS26VoiceBank.swift" "$M/MSMS26DSP.swift" "$M/MSMS26VoiceLanes.swift" \
    "$M"/MSFactoryPresets*.swift "$M/MSRouterSetupsMultiCord.swift"
(cd "$work/ms26" && "$work/ms26cpu") || status=1
exit $status
