#!/bin/sh
# VINTAGE TUBE EQ, VINTAGE GRAPHIC EQ and VINTAGE CONSOLE EQ (Engine/VintageEQDSP.swift) measured
# with sine tones through the real DSP: every stepped frequency and range against the published
# hardware figures, the interactions (low boost + atten, proportional Q, reciprocal cut), the
# amplifier and transformer distortion at the published levels, the VU needle's ballistics, the
# switches, and CPU (each under 2 % of one core). Then the faces: every control pressed, turned and
# dragged through the face's own touch code (UI/VintageEQControls.swift), and every value of every
# control swept through the audio (no dead values, nothing switching itself). tools/vintageeq/audit.swift prints the table and
# the limits. Compiles the sources on Linux, no Xcode. Usage: tools/vintageeq/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
sh "$here/../paramdisplay/lift.sh" "$app" > "$work/paramdisplay.swift"
sed -n "/^cat > \"\$work\/stubs.swift\" <<'SWIFT'$/,/^SWIFT$/p" "$here/../kit/check.sh" | sed '1d;$d' > "$work/stubs.swift"
cat >> "$work/stubs.swift" <<'SWIFT'
final class SampleBuffer {
    let capacity: Int
    let pointer: UnsafeMutablePointer<Float>
    init(capacity: Int) { self.capacity = max(capacity, 1); pointer = .allocate(capacity: self.capacity); pointer.initialize(repeating: 0, count: self.capacity) }
    deinit { pointer.deallocate() }
}
SWIFT
cp "$here/audit.swift" "$work/main.swift"
# The 2x oversampler the graphic runs its network in (its file needs the rack's module base).
awk '/^final class Oversampler2x/,/^}/' "$app/Catalog/Modules/FXKit.swift" > "$work/oversampler.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name VintageEQCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" "$work/oversampler.swift" \
    "$app/Catalog/ParameterMap.swift" "$app/Catalog/Modules/ParameterDisplay.swift" "$work/paramdisplay.swift" "$app/Engine/AudioProcessor.swift" \
    "$app/Engine/DSPKit.swift" "$app/Engine/KitCore.swift" "$app/Engine/KitDSP.swift" "$app/Engine/PrismEQDSP.swift" "$app/Engine/PrismLinearPhase.swift" "$app/Engine/PrismSpectral.swift" "$app/Engine/Sidechain.swift" "$app/Model/AudioTrackInput.swift" \
    "$app/Engine/VectorOps.swift" "$app/Engine/VintageEQDSP.swift" "$app/UI/VintageEQArt.swift" "$app/UI/VintageEQControls.swift"
"$work/check"
