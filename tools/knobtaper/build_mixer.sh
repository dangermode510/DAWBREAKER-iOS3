#!/bin/sh
# Builds the mixer audit (mixer_main.swift) into $1: the channel strip's fader, pan, spread and
# send code lifted out of Engine/AudioGraph.swift into a stand-in node (as tools/sends/check.sh
# does) with the strip's own glide settings, and the mixer's laws and readouts lifted from the UI.
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
swiftc=${SWIFTC:-swiftc}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
OUT=$1
awk '/^enum SendMode:/,/^}/' "$APP/Model/SendModes.swift" > "$OUT/mode.swift"
awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$APP/Engine/RealtimeLock.swift" > "$OUT/buf.swift"
sed -i.bak '1s/^/import Foundation\n/' "$OUT/mode.swift" "$OUT/buf.swift" && rm -f "$OUT"/*.bak
{
  echo "import Foundation"
  echo "enum TrackKind { case audio, midi, bus, master }"
  echo "final class ChannelNode {"
  echo "  let kind: TrackKind; let left: SampleBuffer; let right: SampleBuffer"
  awk '/    var trim = SmoothedValue\(1\)/{p=1} p{print} /    var panBypassed = false/{exit}' "$APP/Engine/AudioGraph.swift"
  echo "  var telemetry = ChannelTelemetry()"
  echo "  init(kind: TrackKind, maximumFrames: Int) { bank = SendBank(capacity: 8); banks = [bank]; self.kind = kind; left = SampleBuffer(capacity: maximumFrames); right = SampleBuffer(capacity: maximumFrames); tapLeft = SampleBuffer(capacity: maximumFrames); tapRight = SampleBuffer(capacity: maximumFrames); tapGainRamp = SampleBuffer(capacity: maximumFrames) }"
  echo "  func configureSmoothing(sampleRate: Double) {"
  # The strip's own lines (Engine/AudioGraph.swift ChannelNode.configureSmoothing).
  grep -E '^ +(trim|fader|pan|stereoWidth|audible)\.configure|^ +bank\.configure' "$APP/Engine/AudioGraph.swift"
  echo "  }"
  awk '/    @inline\(__always\) func renderFaderAndPan/{p=1} /^\/\/\/ One channel and the rack it had/{p=0} p{print}' "$APP/Engine/AudioGraph.swift" | sed '$d'
} > "$OUT/node.swift"
{ echo "import Foundation"
  echo "enum LongFader {"; awk '/    static func position\(forDecibels dB: Double\)/{p=1} p{print} p&&/^    }$/{n++} n==2{exit}' "$APP/UI/Hardware.swift"; echo "}"
  awk '/^enum StripLevel/,/^}/' "$APP/UI/MixerStripParts.swift"
  awk '/^enum PanReadout/,/^}/' "$APP/UI/AnalogKit.swift"; } > "$OUT/laws.swift"
sh "$here/../paramdisplay/lift.sh" "$APP" clock > "$OUT/paramdisplay.swift"
cp "$here/mixer_main.swift" "$OUT/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name KnobTaperMixer -o "$OUT/mixer" "$OUT/main.swift" "$here/taper.swift" "$here/../knobdepth/measure.swift" \
    "$APP/Catalog/ParameterMap.swift" "$APP/Catalog/Modules/ParameterDisplay.swift" "$OUT/paramdisplay.swift" \
    "$APP/Engine/VectorOps.swift" "$APP/Engine/Telemetry.swift" "$APP/Engine/AudioProcessor.swift" "$APP/Engine/NativeMixer.swift" \
    "$OUT/buf.swift" "$OUT/mode.swift" "$OUT/node.swift" "$OUT/laws.swift" 2>&1 | grep -v warning || true
