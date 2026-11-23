#!/bin/sh
# Clip Aurora: pure cursor-motion checks plus source guards. No SwiftUI or Xcode required.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
view="$app/UI/ClipAuroraView.swift"
region="$app/UI/TracksRegionView.swift"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# Never hide clip contents with a black plate or restore the original hairline mesh.
if grep -Fq 'Color.black.opacity(0.93)' "$view"; then
    echo "FAIL: opaque clip cloud returned"; exit 1
fi
if grep -Fq 'let strands = 14' "$view" || grep -Fq 'for i in 0..<28' "$view"; then
    echo "FAIL: old hairline strands/particles returned"; exit 1
fi
grep -Fq 'for layer in 0..<3' "$view"
grep -Fq 'var clouds: [Cloud] = []' "$view"
grep -Fq 'ClipAuroraRevealMask: View' "$view"
grep -Fq 'surface.fill(cloud.outline(), with: .linearGradient' "$view"
grep -Fq 'surface.blendMode = .destinationOut' "$view"
grep -Fq 'haze.addFilter(.blur(radius: 4))' "$view"
grep -Fq 'static let revealRadius: CGFloat = 16' "$view"
grep -Fq 'static let pushRadius: CGFloat = 24' "$view"
grep -Fq 'else if region.kind == .midi, !auroraHidesMidiNotes' "$region"
grep -Fq '.mask(ClipAuroraRevealMask(sweeps: auroraSweeps))' "$region"
grep -Fq '!(session.takeInProgress && region.id == session.recordRegionID)' "$region"
grep -Fq 'color: track.color.color' "$region"
grep -Fq 'region.lengthBeats > Double(session.beatsPerBar)' "$region"
grep -Fq 'let dx = p.x - previous.point.x' "$region"
grep -Fq 'auroraCleanupPending' "$region"
grep -Fq '.allowsHitTesting(false)' "$region"

{
    echo 'import Foundation'
    awk '/^enum ClipAuroraMotion/,/^}/' "$view"
    cat <<'SWIFT'
func check(_ ok: Bool, _ label: String) {
    if !ok { fputs("FAIL: \(label)\n", stderr); exit(1) }
}
check(ClipAuroraMotion.speed(.zero) == 0, "resting cursor")
check(ClipAuroraMotion.speed(CGSize(width: 460, height: 0)) == 1, "fast cursor")
check(ClipAuroraMotion.speed(CGSize(width: 10_000, height: -10_000)) == 1, "speed clamp")
check(ClipAuroraMotion.influence(distance: 0, radius: 50) == 1, "push at pointer")
check(ClipAuroraMotion.influence(distance: 50, radius: 50) == 0, "push falloff")
check(ClipAuroraMotion.influence(distance: -50, radius: 50) == 0, "symmetric falloff")
check(ClipAuroraMotion.influence(distance: 20, radius: 50) ==
      ClipAuroraMotion.influence(distance: -20, radius: 50), "symmetric response")
check(ClipAuroraMotion.life(age: 0) == 1, "new gesture")
check(ClipAuroraMotion.life(age: ClipAuroraMotion.trailSeconds) == 0, "expired gesture")
check(ClipAuroraMotion.revealRadius == 16, "cursor-size MIDI reveal")
check(ClipAuroraMotion.pushRadius == 24, "small water-like displacement")
check(ClipAuroraMotion.displacement(dx: 0, dy: 0, radius: 24, speed: 1) == 8, "local push")
check(ClipAuroraMotion.displacement(dx: 24, dy: 0, radius: 24, speed: 1) == 0, "no wide x push")
check(ClipAuroraMotion.displacement(dx: 0, dy: 24, radius: 24, speed: 1) == 0, "no wide y push")
print("Clip Aurora ribbon motion: pass")
SWIFT
} > "$work/main.swift"
swiftc "$work/main.swift" -o "$work/aurora"
"$work/aurora"
echo "Clip Aurora source checks: pass"
