#!/bin/sh
# Send modes on Linux (no Xcode): lifts ChannelNode's fader / pan / send code out of
# Engine/AudioGraph.swift into a small stand-in node and checks Pre Fader, Post Fader and
# Post Pan against the channel strip's order (inserts, sends, fader, pan), mute, and a moving
# fader. Usage: tools/sends/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-${SWIFTC:-swiftc}}
case "$SWIFTC" in */native/swiftc) ;; *) export DAW_SWIFTC="$SWIFTC"; SWIFTC="$here/../native/swiftc" ;; esac   # links the native C++ core
OUT=$(mktemp -d)
awk '/^enum SendMode:/,/^}/' "$APP/Model/SendModes.swift" > "$OUT/mode.swift"
awk '/^final class SampleBuffer/,/^}/; /^final class SampleDelay/,/^}/' "$APP/Engine/RealtimeLock.swift" > "$OUT/buf.swift"
awk '/^enum ControlGlide/,/^}/' "$APP/Catalog/ParameterMap.swift" >> "$OUT/buf.swift"   # the knobs' glide time
sed -i.bak '1s/^/import Foundation\n/' "$OUT/mode.swift" "$OUT/buf.swift" && rm -f "$OUT"/*.bak
{
  echo "import Foundation"
  echo "typealias ParameterID = String"
  echo "enum TrackKind { case audio, midi, bus, master }"
  echo "final class ChannelNode {"
  echo "  let kind: TrackKind; let left: SampleBuffer; let right: SampleBuffer"
  awk '/    var trim = SmoothedValue\(1\)/{p=1} p{print} /    var panBypassed = false/{exit}' "$APP/Engine/AudioGraph.swift"
  echo "  var telemetry = ChannelTelemetry()"
  echo "  init(kind: TrackKind, maximumFrames: Int) { bank = SendBank(capacity: 8); banks = [bank]; self.kind = kind; left = SampleBuffer(capacity: maximumFrames); right = SampleBuffer(capacity: maximumFrames); tapLeft = SampleBuffer(capacity: maximumFrames); tapRight = SampleBuffer(capacity: maximumFrames); tapGainRamp = SampleBuffer(capacity: maximumFrames) }"
  echo "  func configureSmoothing(sampleRate: Double) {"
  echo "    fader.configure(smoothingSeconds: 0.02, sampleRate: sampleRate); pan.configure(smoothingSeconds: 0.02, sampleRate: sampleRate)"
  echo "    stereoWidth.configure(smoothingSeconds: 0.02, sampleRate: sampleRate); audible.configure(smoothingSeconds: 0.01, sampleRate: sampleRate)"
  echo "    bank.configure(sampleRate: sampleRate)"
  echo "  }"
  awk '/    @inline\(__always\) func renderFaderAndPan/{p=1} /^\/\/\/ One channel and the rack it had/{p=0} p{print}' "$APP/Engine/AudioGraph.swift" | sed '$d'
} > "$OUT/node.swift"
"$SWIFTC" -O "$APP/Engine/VectorOps.swift" "$APP/Engine/Telemetry.swift" "$APP/Engine/AudioProcessor.swift" "$APP/Engine/NativeMixer.swift" \
  "$OUT/buf.swift" "$OUT/mode.swift" "$OUT/node.swift" "$here/main.swift" -o "$OUT/sends"
"$OUT/sends"
