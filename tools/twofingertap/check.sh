#!/bin/sh
# The undo / redo taps (Editors/TwoFingerTapEligibility.swift: UndoTapRule, UndoTapSequence),
# Foundation only: three fingers tap = undo, two such taps close together = redo; two fingers
# never (they are the context menu).
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failures: [String] = []
var passed = 0
func check(_ value: Bool, _ name: String) { if value { passed += 1 } else { failures.append(name) } }
func tap(_ n: Int, peak: Int? = nil, _ d: Double, _ t: Double, cancelled: Bool = false) -> Bool {
    UndoTapRule.isTap(touchCount: n, peakTouchCount: peak ?? n, duration: d, travel: t, cancelled: cancelled)
}
check(tap(3, 0.2, 4), "a short still three-finger tap")
check(tap(3, 0.35, 10), "inclusive limits")
check(!tap(2, 0.2, 4), "two fingers are the context menu, never undo")
check(!tap(1, 0.2, 4), "one finger")
check(!tap(4, 0.2, 4), "four fingers")
check(!tap(3, peak: 4, 0.2, 4), "a fourth finger joined")
check(!tap(3, peak: 2, 0.2, 4), "the third finger came after one lifted")
check(!tap(3, 0.351, 4), "a three-finger hold")
check(!tap(3, 0.2, 10.1), "a three-finger move")
check(!tap(3, 0.2, 4, cancelled: true), "cancelled by the system")
check(!tap(3, -0.1, 4) && !tap(3, 0.2, .infinity) && !tap(3, .nan, 4), "bad readings")

var s = UndoTapSequence()
check(s.tap(at: 10) == .undoUnlessAnotherTap, "a first tap waits")
check(s.windowEnded(for: 10), "alone, it undoes when its window ends")
check(!s.windowEnded(for: 10), "only once")
check(s.tap(at: 20) == .undoUnlessAnotherTap && s.tap(at: 20.25) == .redo, "two taps 0.25 s apart redo")
check(!s.windowEnded(for: 20), "the pair's first tap never undoes")
check(s.tap(at: 30) == .undoUnlessAnotherTap && s.tap(at: 30.31) == .undoUnlessAnotherTap, "0.31 s apart: two separate taps")
check(!s.windowEnded(for: 30) && s.windowEnded(for: 30.31), "each tap answers for its own window")
check(s.tap(at: 40) == .undoUnlessAnotherTap && s.tap(at: 40.1) == .redo && s.tap(at: 40.2) == .undoUnlessAnotherTap,
      "a third tap starts over")
check(UndoTapRule.doubleTapWindow == 0.3 && UndoTapRule.fingers == 3, "constants")
print("twofingertap: \(passed) passed, \(failures.count) failed")
if !failures.isEmpty { for failure in failures { print("FAIL: \(failure)") }; exit(1) }
SWIFT
"$swiftc" "$here/../../DAWBREAKER.swiftpm/Editors/TwoFingerTapEligibility.swift" "$work/main.swift" -o "$work/check"
"$work/check"
