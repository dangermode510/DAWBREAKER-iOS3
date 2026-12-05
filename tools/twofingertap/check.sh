#!/bin/sh
# The piano-roll undo and optional redo tap gates (Foundation only).
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failures: [String] = []
func check(_ value: Bool, _ name: String) { if !value { failures.append(name) } }
check(TwoFingerTapEligibility.accepts(touchCount: 2, duration: 0.2, travel: 4), "ordinary tap")
check(TwoFingerTapEligibility.accepts(touchCount: 2, duration: 0.35, travel: 12), "inclusive limits")
check(!TwoFingerTapEligibility.accepts(touchCount: 1, duration: 0.2, travel: 4), "single touch")
check(!TwoFingerTapEligibility.accepts(touchCount: 3, duration: 0.2, travel: 4), "three touch system gesture")
check(!TwoFingerTapEligibility.accepts(touchCount: 2, duration: 0.351, travel: 4), "long gesture")
check(!TwoFingerTapEligibility.accepts(touchCount: 2, duration: 0.2, travel: 12.1), "scroll or pinch")
check(!TwoFingerTapEligibility.accepts(touchCount: 2, duration: -0.1, travel: 4), "invalid duration")
check(!TwoFingerTapEligibility.accepts(touchCount: 2, duration: 0.2, travel: .infinity), "nonfinite movement")
check(!TwoFingerTapEligibility.accepts(touchCount: 2, duration: 0.2, travel: 4, cancelled: true), "cancelled system touch")
typealias Action = TwoFingerTapEligibility.Action
func action(_ fingers: Int, _ duration: Double, _ travel: Double,
            cancelled: Bool = false, redo: Bool = true) -> Action? {
    TwoFingerTapEligibility.action(touchCount: fingers, duration: duration, travel: travel,
                                   cancelled: cancelled, redoEnabled: redo)
}
check(action(2, 0.2, 4) == .undo, "undo stays assigned to two fingers")
check(action(3, 0.2, 4) == .redo, "three-finger redo")
check(action(3, 0.3, 8) == .redo, "inclusive redo limits")
check(action(3, 0.2, 4, redo: false) == nil, "redo requires an owner")
check(action(3, 0.301, 4) == nil, "three-finger hold")
check(action(3, 0.2, 8.1) == nil, "three-finger navigation")
check(action(3, 0.2, 4, cancelled: true) == nil, "system cancellation")
check(action(4, 0.2, 4) == nil, "four fingers")
check(TwoFingerTapEligibility.action(touchCount: 3, peakTouchCount: 2, duration: 0.2,
                                     travel: 4, redoEnabled: true) == nil, "third contact arrived after a lift")
check(TwoFingerTapEligibility.action(touchCount: 3, peakTouchCount: 3, duration: 0.2,
                                     travel: 4, redoEnabled: true) == .redo, "three contacts together")
if failures.isEmpty { print("twofingertap: 19 passed, 0 failed") }
else { for failure in failures { print("FAIL: \(failure)") }; exit(1) }
SWIFT
"$swiftc" "$here/../../DAWBREAKER.swiftpm/Editors/TwoFingerTapEligibility.swift" "$work/main.swift" -o "$work/check"
"$work/check"
