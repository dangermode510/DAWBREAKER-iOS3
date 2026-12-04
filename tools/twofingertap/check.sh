#!/bin/sh
# The piano-roll two-finger undo tap's motion and duration gate (Foundation only).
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
if failures.isEmpty { print("twofingertap: 9 passed, 0 failed") }
else { for failure in failures { print("FAIL: \(failure)") }; exit(1) }
SWIFT
"$swiftc" "$here/../../DAWBREAKER.swiftpm/Editors/TwoFingerTapEligibility.swift" "$work/main.swift" -o "$work/check"
"$work/check"
