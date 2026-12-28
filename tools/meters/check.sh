#!/bin/sh
# Meter accuracy on Linux (no Xcode): lifts the meters' pure code out of the app (the channel
# and plug-in meters and VU ballistics from UI/DisplayClock.swift, the telemetry and true-peak
# meter, a rack slot's output meter from Engine/AudioGraph.swift, the LED scales from
# UI/AnalogKit.swift, the tuner's pitch tracker) and runs R METERS (Tests/MeterAccuracySelfTest.swift).
# Usage: tools/meters/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-${SWIFTC:-swiftc}}
OUT=$(mktemp -d)
cat > "$OUT/stubs.swift" <<'SWIFT'
import Foundation
typealias ParameterID = String
typealias ParameterValues = [String: Double]
protocol ObservableObject: AnyObject {}
struct MeterWillChange { func send() {} }
extension ObservableObject { var objectWillChange: MeterWillChange { MeterWillChange() } }
enum SelfTest {}
SWIFT
{
  echo "import Foundation"
  awk '/^enum Gain/,/^}/' "$APP/Catalog/ParameterMap.swift"
  awk '/^enum ControlGlide/,/^}/' "$APP/Catalog/ParameterMap.swift"   # SlotNode's Dry/Wet glide
  grep '^enum MeterPoint' "$APP/UI/DisplayClock.swift"
  for t in '^final class ClipLightBox' '^protocol MeterLayerTarget' '^struct LayerMeterRef' '^enum MeterSettings' '^enum VUScale' '^struct VUBallistics' '^final class ChannelMeter' '^final class ModuleMeter'; do
    awk -v start="$t" '$0 ~ start {p=1} p {print} p && /^}/ {exit}' "$APP/UI/DisplayClock.swift"
  done
  awk '/^struct EvenMeterScale/,/^}/' "$APP/UI/AnalogKit.swift"
  awk '/^struct PitchTracker/,/^}/' "$APP/Engine/PitchCorrection.swift"
  awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$APP/Engine/RealtimeLock.swift"
  awk '/^final class RenderScratch/,/^}/; /^final class SlotNode/,/^}/' "$APP/Engine/AudioGraph.swift"
  echo "final class AUv3Unit { var latencySamples: Int { 0 }; struct MIDIEventBytes { var length: Int = 0; var umpWord0: UInt32 = 0; var umpWord1: UInt32 = 0; var sampleOffset: Int32 = 0; var b0: UInt8 = 0, b1: UInt8 = 0, b2: UInt8 = 0; var port: UInt8 = 0 } }"
  awk '/^final class MIDIActiveTable /,/^}/' "$APP/Engine/MIDI2Event.swift"
  echo "enum MasterPitchMIDI {"
  awk '/    static let keys = /; /    static let transitionCapacity = /' "$APP/Engine/MasterPitchMIDI.swift"
  echo "}"
  echo "final class ChannelNode {}   // SlotNode.channel: only the graph sets it"
} > "$OUT/lifted.swift"
cat > "$OUT/main.swift" <<'SWIFT'
import Foundation
var fails = 0, passes = 0
SelfTest.meterAccuracyRegressions { ok, message in
    if ok { passes += 1; print("PASS", message) } else { fails += 1; print("FAIL", message) }
}
print(fails == 0 ? "R METERS: all \(passes) passed" : "R METERS: \(fails) FAILED")
exit(fails == 0 ? 0 : 1)
SWIFT
"$SWIFTC" -O -swift-version 5 -module-name MeterCheck -o "$OUT/check" "$OUT/stubs.swift" "$OUT/lifted.swift" \
  "$APP/Engine/Telemetry.swift" "$APP/Engine/VectorOps.swift" "$APP/Engine/AudioProcessor.swift" \
  "$APP/Tests/MeterAccuracySelfTest.swift" "$OUT/main.swift"
"$OUT/check"
