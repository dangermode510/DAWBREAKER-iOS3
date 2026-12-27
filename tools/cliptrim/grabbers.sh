#!/bin/sh
# Clip trim paint follows the cycle ruler, without changing the larger trim hit zone.
# Lift the actual Swift types, exercising the same geometry on Linux without SwiftUI.
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
    echo 'import Foundation'
    sed -n '/^enum CycleRulerGeometry {$/,/^}$/p' "$app/UI/TracksRuler.swift"
    sed -n '/^enum RegionEdge {$/,/^}$/p' "$app/Model/Regions.swift"
    sed -n '/^enum ClipSlice {$/,/^}$/p' "$app/Model/Timeline.swift"
    # RegionEdge.layered needs only the clip's start; hit()/zone() use no model state.
    echo 'struct Region { var startBeats: Double }'
} > "$work/geometry.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0
func check(_ ok: Bool, _ label: String) {
    guard ok else { fatalError(label) }
    passed += 1
}
func near(_ a: CGFloat, _ b: CGFloat) -> Bool { abs(a - b) < 1e-6 }

for ppb in [0.5, 2, 20, 40, 200, 4_000.0] {
    for beats in [0.002, 0.25, 1, 4, 16, 128, 10_000.0] {
        let w = CGFloat(max(0.001, ppb * beats))
        let zone = CGFloat(RegionEdge.zone(width: Double(w)))
        let expectedWidth = min(6, zone)
        check(near(zone, min(24, w / 4)), "existing hit zone remains 24pt/quarter")
        check(RegionEdge.hit(x: Double(w / 2), width: Double(w)) == .middle, "short clip centre still moves")
        for h in [CGFloat(32), 48, 104, 200] {
            let fullBars = CycleRulerGeometry.endBars(x0: 0, x1: w, width: w, height: h, capLimit: zone)
            let fullGrips = CycleRulerGeometry.gripRects(x0: 0, x1: w, width: w, height: h, capLimit: zone)
            check(fullBars.count == 2 && fullGrips.count == 6, "two real end bars, exactly three lines each")
            check(fullBars.allSatisfy { near($0.width, expectedWidth) && near($0.height, h) }, "thin full-height caps stay inside trim zones")
            check(near(fullBars[0].minX, 0) && near(fullBars[1].maxX, w), "paint anchored on actual ends")
            check(RegionEdge.hit(x: Double(fullBars[0].midX), width: Double(w)) == .start, "left painted grip trims")
            check(RegionEdge.hit(x: Double(fullBars[1].midX), width: Double(w)) == .end, "right painted grip trims")
            for (index, bar) in fullBars.enumerated() {
                let lines = Array(fullGrips[index * 3..<(index + 1) * 3])
                check(lines.allSatisfy {
                    $0.width > 0 && $0.width <= 0.65 && near($0.height, 8)
                    && near($0.midY, h / 2) && $0.minX >= bar.minX && $0.maxX <= bar.maxX
                }, "three fine centered lines contained by cap")
                check(near(lines[1].midX, bar.midX), "middle line centered")
                check(near(lines[1].midX - lines[0].midX, bar.width / 4)
                      && near(lines[2].midX - lines[1].midX, bar.width / 4), "equally spaced grip lines")
                let local = CycleRulerGeometry.gripRects(in: CGRect(origin: .zero, size: bar.size))
                check(zip(local, lines).allSatisfy { pair in
                    near(pair.0.minX + bar.minX, pair.1.minX)
                    && near(pair.0.minY + bar.minY, pair.1.minY)
                    && near(pair.0.width, pair.1.width) && near(pair.0.height, pair.1.height)
                }, "small per-cap Canvas uses exact cycle grip geometry")
            }
            // Same clip sliced at various positions, including a long clip spanning an
            // entire viewport. Width of painted view must stay bounded to visible part.
            for lane: Double in [80, 320, 1024, 1366] {
                for left in [-Double(w) - 1, -Double(w) + 3, -Double(w) / 2, -10, 0, lane - 3, lane + 1] {
                    let slice = ClipSlice.visible(left: left, width: Double(w), laneWidth: lane)
                    guard slice.hi > slice.lo else { continue }
                    let lo = CGFloat(slice.lo)
                    let sw = max(CGFloat(1), CGFloat(slice.hi - slice.lo))
                    let x0 = -lo, x1 = w - lo
                    let bars = CycleRulerGeometry.endBars(x0: x0, x1: x1, width: sw, height: h, capLimit: zone)
                    let lines = CycleRulerGeometry.gripRects(x0: x0, x1: x1, width: sw, height: h, capLimit: zone)
                    let visibleEnds = fullBars.filter { $0.maxX - lo > 0 && $0.minX - lo < sw }
                    check(bars.count == visibleEnds.count && lines.count == bars.count * 3, "no fake viewport-edge caps or lines")
                    check(bars.count <= 2 && lines.count <= 6, "constant drawing cost on arbitrarily long zoomed clip")
                    check(sw <= CGFloat(lane + 2 * ClipSlice.margin) + 1e-6, "slice stays viewport-sized")
                    for (actual, expected) in zip(bars, visibleEnds) {
                        check(near(actual.minX, expected.minX - lo) && near(actual.maxX, expected.maxX - lo),
                              "slice keeps real end at same song point")
                    }
                }
            }
        }
    }
}
// The unchanged default cycle width is still min(6, range/3), distinct from clip hit-zone limits.
for length in [CGFloat(0.25), 2, 8, 15, 30, 100] {
    let bars = CycleRulerGeometry.endBars(x0: 10, x1: 10 + length, width: 300, height: 22)
    check(bars.count == 2 && bars.allSatisfy { near($0.width, min(6, length / 3)) }, "cycle default paint unchanged")
}
print("clip trim grabber geometry: \(passed) passed")
SWIFT
"$swiftc" -O "$work/geometry.swift" "$work/main.swift" -o "$work/geometry"
"$work/geometry"

python3 - "$app" <<'PYTEST'
from pathlib import Path
import sys
app=Path(sys.argv[1])
region=(app/'UI/TracksRegionView.swift').read_text()
grip=region.split('private func edgeGrabbers(',1)[1].split('    /// Scissors held down:',1)[0]
assert 'edgeGrabbers(height: h, lo: lo, width: sw)' in region
assert region.index('edgeGrabbers(height: h, lo: lo, width: sw)') < region.index('if isSelected {\n                    handle.offset')
assert 'CGFloat(RegionEdge.zone(width: Double(w)))' in grip
assert 'CycleRulerGeometry.endBars' in grip and 'CycleRulerGeometry.gripRects' in grip
assert grip.count('capLimit: capLimit') == 1 and 'let x0 = -lo, x1 = w - lo' in grip
assert grip.count('Canvas {') == 1 and grip.count('context.fill(') == 2
assert 'if !bars.isEmpty' in grip and 'ForEach(bars.indices, id: \.self)' in grip
assert '.frame(width: bar.width, height: bar.height)' in grip and '.offset(x: bar.minX)' in grip
assert '.frame(width: sw, height: h, alignment: .topLeading)' in grip and '.allowsHitTesting(false)' in grip
assert 'let quiet = region.muted || heldQuiet' in grip
assert 'tint.lighter(isSelected ? 0.22 : 0.14).opacity(quiet ? (isSelected ? 0.42 : 0.32) : 1)' in grip
assert 'Color.black.opacity(isSelected ? 1 : 0.80)' in grip
assert 'region.kind' not in grip and 'gesture(' not in grip and 'onTap' not in grip
assert 'Capsule()' not in grip and 'Rectangle().fill' not in grip
assert region.count('ClipPointerRule.action(') >= 2 and '.gesture(regionDrag(height: h))' in region
assert 'fadeHandles(lo: lo, height: h)' in region and 'RubberBandDrag.finishMarquee' in region
print('clip trim grabber source: shared cycle geometry, clip pigment, quiet/selected styling, narrow hit-transparent cap Canvases for audio and MIDI')
PYTEST
