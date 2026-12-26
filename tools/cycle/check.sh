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
                let handles = g.gripRects(x0: x0, x1: x1, width: width, height: cycle)
                check(band.minX >= 0 && band.maxX <= width, "bounded band")
                check(abs(band.width - max(0, min(width, x1) - max(0, x0))) < 1e-7, "no added min width")
                check([0, 3, 6].contains(handles.count), "exact three lines per grip")
                check(handles.allSatisfy { $0.minX >= x0 && $0.maxX <= x1 && $0.minY >= 0 && $0.maxY <= cycle }, "no grip exceeds cycle")
                if x0 >= 0 && x1 <= width { check(handles.count == 6, "both real grips") }
                if x0 + 15 <= 0 && x1 - 15 >= width { check(handles.isEmpty, "no invented viewport-edge grips") }
            }
        }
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
