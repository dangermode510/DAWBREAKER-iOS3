#!/bin/sh
# KARATE SAMPLER (Engine/Kit/Chop*.swift) on Linux, no Xcode: builds the kit DSP with the kit check's
# stand-ins and runs R CHOP (Tests/ChopSelfTest.swift): pads, stems, modes, outputs, auto-chop,
# the coloured overview. Usage: tools/chop/check.sh [path/to/swiftc] [--cpu]
# (--cpu prints % of one core while playing; fails over 2 %.)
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
ChopSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("chop: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
var over = false
if CommandLine.arguments.contains("--cpu") {
    print("CPU (% of one core, 48 kHz, 256-frame blocks):")
    for (name, pct) in ChopSelfTest.cpu() {
        print("  " + name.padding(toLength: 20, withPad: " ", startingAt: 0) + String(format: "%7.3f %%", pct))
        if pct > 2 { over = true }
    }
}
exit(failed.isEmpty && !over ? 0 : 1)
SWIFT
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name ChopCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Model/ChopKeys.swift" "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Tests/ChopSelfTest.swift"
"$work/check" $cpu

# Protect pad addresses through the actual live MIDI and piano roll routing, not just the HID table.
grep -qF 'isSequencerRow(id) || playsBreaKing(id) || playsKarateSampler(id)' "$app/Model/Session+BeatSequencer.swift"
grep -qF 'return typeID == Chop.typeID' "$app/Model/Session+BeatSequencer.swift"
grep -qF 'project.key.scaleLock && !project.isPadTrack(track.id)' "$app/Engine/AudioEngine.swift"
grep -qF 'ignoresSong: project.isPadTrack(track.id)' "$app/Engine/AudioEngine.swift"
grep -qF '(project.playsBreaKing(trackID) || project.playsKarateSampler(trackID)) ? 0' "$app/Model/Session+Notes.swift"
echo "Karate pad routing source checks passed"
