#!/bin/sh
# Track Freeze on Linux, no Xcode (Model/TrackFreeze.swift):
#   rules  the lock (what a Pre Fader / Source Only render holds), which tracks a ❄ press acts
#          on, the render length, the one-time ❄ header default;
#   CPU    a frozen track's playback (the engine's own region mix, ChannelNode.mixRegion) timed
#          against the live track it replaces (a kit instrument playing an 8-note chord through
#          QUADPRESS and HALO), and 1,000 frozen tracks at once.
# Usage: tools/freeze/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
sh "$(dirname "$0")/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"   # what ParameterDisplay reads from the modules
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

# ClipBuffer, RegionPlay and ChannelNode.mixRegion exactly as the app has them (as tools/perf does).
{
  echo "import Foundation"
  awk '/^final class ClipBuffer/,/^}/' "$app/Engine/AudioClips.swift"
  awk '/^struct RegionPlay/,/^}/' "$app/Engine/AudioClips.swift"
  echo "enum ChannelNode {"
  awk '/static func mixRegion/{p=1} p{print} p&&/^    }$/{exit}' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift" | sed 's/@inline(__always) static func/static func/'
  echo "}"
} > "$work/mix.swift"
cp "$here/main.swift" "$work/main.swift"
# Scales without the MusicalKey extension (PITCHLINE's keys; MusicalKey lives in the project model).
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -swift-version 5 -module-name FreezeCheck -o "$work/check" "$work/stubs.swift" "$work/mix.swift" "$work/main.swift" \
    "$app/Model/TrackFreeze.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Engine/VectorOps.swift" "$app/Engine/WavePeaks.swift" "$app/Engine/ClipMemory.swift" "$app/Engine/ClipPrefetch.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Tests/KitSelfTest.swift"
"$work/check"
