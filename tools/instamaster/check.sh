#!/bin/sh
# Insta-Master's mastering chain (Engine/InstaMasterChain.swift) on Linux, no Xcode: a made-up
# mix (quiet, muddy, a harsh ring, wide bass) goes through all seven stages with every CHARACTER;
# the master must land on its loudness target within 1 LU with true peak under the ceiling, every
# stage must report the controls it set, a stage's latency must not move the song, the tube EQ's
# boost per step is measured, a silent song is refused, and the whole chain's time is printed.
# The show (Model/InstaMasterPerformance.swift): each plug-in's controls go from where they were to
# exactly the setting, one way, a control at a time, in a few seconds a plug-in.
# Usage: tools/instamaster/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
case "$swiftc" in */native/swiftc) ;; *) export DAW_SWIFTC="$swiftc"; swiftc="$here/../native/swiftc" ;; esac   # links the native C++ core
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
awk '/^extension MusicalKey \{/{skip=1} !skip{print} skip&&/^}$/{skip=0}' "$app/Model/Scales.swift" > "$work/Scales.swift"
cat >> "$work/stubs.swift" <<'SWIFT'
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
SWIFT
cp "$here/audit.swift" "$work/main.swift"
# The 2x oversampler the tube EQ runs in (its file needs the rack's module base).
awk '/^final class Oversampler2x/,/^}/' "$app/Catalog/Modules/FXKit.swift" > "$work/oversampler.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name InstaMasterCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/oversampler.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Model/MIDI2Voice.swift" "$app/Engine/MIDI2Event.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" "$app/Engine/DSPKit.swift" \
    "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PitchCorrection.swift" "$work/Scales.swift" "$app/Engine/VectorOps.swift" "$app"/Engine/Kit/*.swift "$app/Engine/NoteName.swift" "$app/Engine/ImmersiveLoudnessMeter.swift" \
    "$app/Engine/VintageEQDSP.swift" "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" \
    "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" "$app/UI/VintageEQArt.swift" "$app/UI/VintageEQControls.swift" "$app/UI/KnobWeight.swift" "$app/Engine/InstaMasterChain.swift" "$app/Model/InstaMasterPerformance.swift" \
    "$app/Stock/ConsoleE/ConsoleEChannelDSP.swift" "$app/Stock/ConsoleE/CEChannelStripDSP.swift" "$app/Stock/ConsoleE/CEConsoleParameters.swift" \
    2>&1 | grep -E 'error|warning: (var|imm)' || true
"$work/check"
