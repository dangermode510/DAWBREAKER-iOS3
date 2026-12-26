#!/bin/sh
# The cycle's rules on Linux (no Xcode): compiles Model/CycleRuler.swift, the record ring
# (InputRing, lifted out of Engine/AudioInput.swift) with a stand-in RealtimeLock, and
# Tests/CycleSelfTest.swift. Usage: tools/cycle/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
cat > "$work/lock.swift" <<'SWIFT'
import Foundation
final class RealtimeLock {
    private let m = NSLock()
    func lock() { m.lock() }
    func unlock() { m.unlock() }
    func tryLock() -> Bool { m.try() }
    func withLock<T>(_ body: () throws -> T) rethrows -> T { m.lock(); defer { m.unlock() }; return try body() }
}
SWIFT
{ echo "import Foundation"; awk '/^final class InputRing/,/^}/' "$app/Engine/AudioInput.swift"; } > "$work/ring.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
CycleSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("cycle: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/lock.swift" "$work/ring.swift" "$app/Model/CycleRuler.swift" "$app/Tests/CycleSelfTest.swift" "$work/main.swift" -o "$work/cycle"
"$work/cycle"
# The actual pure layout from the ruler, not a second implementation of its math.
{ echo 'import Foundation'; sed -n '/^enum CycleRulerGeometry {$/,/^}$/p' "$app/UI/TracksRuler.swift"; } > "$work/geometry.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0
func check(_ ok: Bool, _ description: String) {
    guard ok else { fatalError(description) }
    passed += 1
}
let g = CycleRulerGeometry.self
for height in [CGFloat(28), 48] {
    let cycle = g.cycleHeight(for: height), chord = g.chordHeight(for: height)
    let scrub = g.scrubTop(for: height)
    check(cycle > 0 && scrub == cycle + chord && height - scrub >= 12, "separate scrub and cycle rows")
    for width in [CGFloat(80), 320, 1024, 1366] {
        for x0 in [CGFloat(-1000), -10, 0, 10, width / 2, width - 1, width, width + 1] {
            for length in [CGFloat(0.25), 2, 8, 15, 30, 100, 1500] {
                let x1 = x0 + length
                let band = g.visibleBand(x0: x0, x1: x1, width: width, height: cycle)
                let caps = g.endBars(x0: x0, x1: x1, width: width, height: cycle)
                let handles = g.gripRects(x0: x0, x1: x1, width: width, height: cycle)
                check(band.minX >= 0 && band.maxX <= width, "bounded band")
                check(abs(band.width - max(0, min(width, x1) - max(0, x0))) < 1e-7, "no added min width")
                check([0, 3, 6].contains(handles.count), "exact three lines per grip")
                check(caps.count * 3 == handles.count, "three lines in each end bar")
                check(caps.allSatisfy { $0.width <= 6 && $0.height == cycle && $0.minX >= x0 && $0.maxX <= x1 }, "thin full height end bars")
                check(handles.allSatisfy { abs($0.midY - cycle / 2) < 1e-7 && $0.width <= 0.65 }, "centered fine grip lines")

                check(handles.allSatisfy { $0.minX >= x0 && $0.maxX <= x1 && $0.minY >= 0 && $0.maxY <= cycle }, "no grip exceeds cycle")
                if x0 >= 0 && x1 <= width { check(handles.count == 6, "both real grips") }
                if x0 + 6 <= 0 && x1 - 6 >= width { check(handles.isEmpty, "no invented viewport-edge grips") }
            }
        }
    }
}
// Exercise the real LocatorPress with presses on the visible cap midpoints and
// the actual centre of the selected range, after a stationary hold.
for ppb in [20.0, 40.0, 200.0] {
    let before = LocatorSpan(start: 8, end: 16)
    let x0 = before.start * ppb, x1 = before.end * ppb
    let caps = g.endBars(x0: x0, x1: x1, width: x1 + 100, height: 22)
    let hits = [Double(caps[0].midX), (x0 + x1) / 2, Double(caps[1].midX)]
    for (index, x) in hits.enumerated() {
        var press = LocatorPress(x: x, x0: x0, x1: x1, beatAt: { $0 / ppb }, span: before,
                                 handMoves: 1, kind: .finger, scrollSeen: false)
        check(!press.track(distance: 0, pressed: .finger, multiTouched: false, scrollActive: false, handMoves: 1)
              && !press.moved, "stationary hold must not move range")
        check(!press.track(distance: ppb, pressed: .finger, multiTouched: false, scrollActive: false, handMoves: 1)
              && press.moved, "one finger subsequent drag must be admitted")
        let next = press.spans(beat: (x + ppb) / ppb, minLength: 1, snap: { $0.rounded() })
        switch index {
        case 0: check(next.snapped == LocatorSpan(start: 9, end: 16), "left cap moves only start")
        case 1: check(next.snapped == LocatorSpan(start: 9, end: 17), "centre moves range unchanged length")
        default: check(next.snapped == LocatorSpan(start: 8, end: 17), "right cap moves only end")
        }
        check(press.track(distance: ppb * 2, pressed: .finger, multiTouched: true, scrollActive: true, handMoves: 1)
              && press.scroll, "two fingers cancel, not edit")
    }
}
print("cycle ruler geometry: \(passed) passed")
SWIFT
"$swiftc" -O "$app/Model/CycleRuler.swift" "$work/geometry.swift" "$work/main.swift" -o "$work/geometry"
"$work/geometry"
# Verify the new face and the actual pointer / song-end hit regions use the shared geometry.
grep -q 'NumberedCycleLayer(drag: session.loopDrag' "$app/UI/TracksRuler.swift"
grep -q 'PlayheadGrabArea(scrubTop: RulerView.scrubTop(for: rulerHeight)' "$app/UI/TracksRuler.swift"
grep -q 'rowTop: RulerView.scrubTop(for: barRuler)' "$app/UI/TracksAreaView.swift"

# A dedicated hit surface is above the playhead/flag in the arrangement rather than
# being a gesture on the painted Canvas or the moving cap. Source gate complements
# the numeric tests; actual hit testing must still be checked on iPad.
python3 - "$app" <<'PYTEST'
from pathlib import Path
import sys
app=Path(sys.argv[1])
ruler=(app/'UI/TracksRuler.swift').read_text()
tracks=(app/'UI/TracksAreaView.swift').read_text()
assert tracks.index('CycleRangeDragSurface(map: live') > tracks.index('SongEndFlag(drag: session.loopDrag')
assert 'height: CycleRulerGeometry.cycleHeight(for: barRuler)' in tracks
surface=ruler.split('struct CycleRangeDragSurface: View {',1)[1].split('private struct NumberedCycleLayer',1)[0]
assert '.frame(width: width, height: height)' in surface
assert '.contentShape(Rectangle())' in surface
assert 'highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(PlayheadView.space))' in surface
assert 'p.spans(beat: map.beat(at: g.location.x)' in surface
assert 'shown: r.shown)' in surface and 'commit: true, snapped: true)' in surface
assert 'if press != nil { step(g) }' in surface
assert 'session.touchScrollActive && kind != .finger' in surface
assert 'reduceMotion || drag.cycleShown != nil ? nil : LocatorBandLayer.settle' in ruler
print('cycle gesture route: fixed topmost row, named coordinates, live unsnapped display, snapped commit')
PYTEST
