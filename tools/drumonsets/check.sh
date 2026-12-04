#!/bin/sh
# The low-only pre-snare transient regression, independent of Apple's Accelerate FFT.
set -eu
here=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failures: [String] = []
func check(_ value: Bool, _ name: String) { if !value { failures.append(name) } }
func e(_ frame: Int, _ strength: Double, _ low: Double, _ mid: Double) -> DrumOnsetEvidence {
    DrumOnsetEvidence(frame: frame, strength: strength, lowShare: low, midShare: mid)
}
let fixture = [e(0, 0.815, 0.86, 0.14), e(166, 0.16, 0.96, 0.04),
               e(184, 1.0, 0.25, 0.29), e(372, 0.403, 0.76, 0.24),
               e(541, 0.16, 0.96, 0.04), e(559, 0.936, 0.25, 0.29)]
let filtered = DrumOnsetClassifier.suppressWeakKickPrecursors(fixture, framesPerSecond: 375)
check(filtered.map(\.frame) == [0, 184, 372, 559], "kick-snare-kick-snare removes only false precursors")
check(DrumOnsetClassifier.suppressWeakKickPrecursors([e(10, 0.16, 0.96, 0.04)], framesPerSecond: 375).count == 1,
      "a standalone low-only hit stays")
check(DrumOnsetClassifier.suppressWeakKickPrecursors([e(10, 0.4, 0.76, 0.24), e(30, 1, 0.25, 0.29)], framesPerSecond: 375).count == 2,
      "a low hit with mid-band content stays")
check(DrumOnsetClassifier.suppressWeakKickPrecursors([e(10, 0.4, 0.96, 0.04), e(36, 1, 0.25, 0.29)], framesPerSecond: 375).count == 1,
      "candidate at the 70 ms boundary is grouped")
check(DrumOnsetClassifier.suppressWeakKickPrecursors([e(10, 0.4, 0.96, 0.04), e(37, 1, 0.25, 0.29)], framesPerSecond: 375).count == 2,
      "candidate outside the look-ahead is retained")
check(DrumOnsetClassifier.suppressWeakKickPrecursors([e(10, 0.7, 0.96, 0.04), e(30, 1, 0.25, 0.29)], framesPerSecond: 375).count == 2,
      "a precursor with comparable strength is retained")
check(DrumOnsetClassifier.suppressWeakKickPrecursors(fixture, framesPerSecond: .nan).count == fixture.count,
      "invalid frame rate leaves events intact")
if failures.isEmpty { print("drumonsets: 7 passed, 0 failed") }
else { for failure in failures { print("FAIL: \(failure)") }; exit(1) }
SWIFT
"$swiftc" "$here/../../DAWBREAKER.swiftpm/Engine/DrumOnsetClassifier.swift" "$work/main.swift" -o "$work/check"
"$work/check"
