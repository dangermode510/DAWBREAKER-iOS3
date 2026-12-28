#!/bin/sh
# PLATINUM SYNTH on Linux, no Xcode: compiles its DSP (Engine/Kit/Platinum*.swift) with the kit
# core and Tests/PlatinumSelfTest.swift against stand-ins for the engine's lock, clock and MIDI
# types, then runs R PLATINUM. Usage: tools/platinum/check.sh [path/to/swiftc] [--cpu]
# --cpu also times every factory preset and the worst case (percent of one core).
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
cpu=""
case "$1" in --cpu) cpu="--cpu"; shift ;; esac
case "$2" in --cpu) cpu="--cpu" ;; esac
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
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
enum ModuleClock {
    nonisolated(unsafe) static weak var host: HostClockBox?
    static var tempo: Double { max(20, host?.tempo ?? 120) }
}
enum PanReadout { static func text(_ v: Double) -> String { String(v) } }
struct ModuleTelemetry {
    var peakLeft: Float = 0, peakRight: Float = 0, gainReductionDecibels: Float = 0, readout: Float = 0
}
enum AUv3Unit {
    struct MIDIEventBytes {
        // Keep 24-byte stride with the native two-word payload: the 4096-event
        // track MIDI-out buffer otherwise wastes 32KiB/track on alignment holes.
        var length: Int = 0
        var umpWord0: UInt32 = 0
        var umpWord1: UInt32 = 0
        var sampleOffset: Int32 = 0
        var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0
        var port: UInt8 = 0
        init(sampleOffset: Int32 = 0, length: Int = 0, b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0,
             umpWord0: UInt32 = 0, umpWord1: UInt32 = 0, port: UInt8 = 0) {
            self.sampleOffset = sampleOffset; self.length = length; self.b0 = b0; self.b1 = b1; self.b2 = b2
            self.umpWord0 = umpWord0; self.umpWord1 = umpWord1; self.port = port
        }
    }
}
protocol StockInstrument: AnyObject {
    func prepare(sampleRate: Double, maximumFrames: Int, clock: HostClockBox)
    func render(_ block: StereoBlock, midi: UnsafePointer<AUv3Unit.MIDIEventBytes>, midiCount: Int)
    func allNotesOff()
}
protocol StockAutomatedInstrument: AnyObject {
    func setAutomatedValue(_ id: String, _ value: Double)
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
PlatinumSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("platinum: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
var over = false
if CommandLine.arguments.contains("--cpu") {
    print("CPU (% of one core, 48 kHz, 256-frame blocks):")
    for (name, pct) in PlatinumSelfTest.cpuReport() {
        print("  " + name.padding(toLength: 34, withPad: " ", startingAt: 0) + String(format: "%7.3f %%", pct))
        if !name.hasPrefix("worst") && pct > 2 { over = true }
    }
    if over { print("  FAIL a factory preset is over 2 % of one core") }
}
exit(failed.isEmpty && !over ? 0 : 1)
SWIFT
if [ -n "$PT_MAIN" ]; then cp "$PT_MAIN" "$work/main.swift"; fi   # a scratch main (debugging)
# Use the real scale definitions for Pitchline; the app-only MusicalKey extension is not needed.
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo $PT_FLAGS -swift-version 5 -module-name PlatinumCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$app/Engine/Kit/PitchLineDSP.swift" "$app/Engine/Kit/PitchLineEngine.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app/Engine/Kit/SynthCore.swift" "$app/Engine/Kit/KitSample.swift" "$app"/Engine/Kit/Platinum*.swift \
    "$app/Engine/NoteName.swift" "$app/Tests/PlatinumSelfTest.swift"
if [ -n "$PT_KEEP" ]; then cp "$work/check" "$PT_KEEP"; exit 0; fi
"$work/check" $cpu
