#!/bin/sh
# DANGER FLUX (Engine/Kit/Flux*.swift) on Linux, no Xcode: builds the kit DSP with the kit check's
# stand-ins and runs R FLUX (Tests/FluxSelfTest.swift).
# Usage: tools/flux/check.sh [path/to/swiftc] [--cpu]  (Swift 6.0.3 works; --cpu prints % of one core per pedal)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
cpu=""
case "$1" in --cpu) cpu="--cpu"; shift ;; esac
case "$2" in --cpu) cpu="--cpu" ;; esac
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
# The kit check's stand-ins for the engine's lock, clock and MIDI types.
sed -n "/cat > \"\$work\/stubs.swift\" <<'SWIFT'/,/^SWIFT\$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
FluxSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("flux: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if CommandLine.arguments.contains("--cpu") {
    print("CPU (% of one core, 48 kHz, 256-frame blocks, noise in):")
    for (name, pct) in FluxSelfTest.cpu() { print("  " + name.padding(toLength: 14, withPad: " ", startingAt: 0) + String(format: "%7.3f %%", pct)) }
}
exit(failed.isEmpty ? 0 : 1)
SWIFT
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name FluxCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Tests/FluxSelfTest.swift"
"$work/check" $cpu
