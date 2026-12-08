#!/bin/sh
# Audio to MIDI (Engine/AudioToMIDI.swift) on Linux (no Xcode): compiles the real extractor with
# the real RealFFT (Engine/FFTConvolver.swift) and tools/cpu/vdsp_shim.swift standing in for
# Accelerate, then runs the in-app R EXTRACT NOTES / R EXTRACT DRUMS cases on the same signals
# (Tests/AnalysisSelfTest.swift): a C major triad then an F, and kick · snare · kick · snare.
# Usage: tools/audiotomidi/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
awk '/^import Accelerate$/ { next } /^\/\/\/ Floats in memory/ { exit } { print }' "$app/Engine/FFTConvolver.swift" > "$work/fft.swift"
grep -q "final class RealFFT" "$work/fft.swift" || { echo "audiotomidi: could not lift RealFFT"; exit 1; }
grep -v '^import Accelerate$' "$app/Engine/AudioToMIDI.swift" > "$work/a2m.swift"
# The signals are the in-app test's own: lift them so the two never drift apart.
awk '/let rate = /{p=1} p{print} /R EXTRACT DRUMS: kick-snare/{exit}' "$app/Tests/AnalysisSelfTest.swift" > "$work/cases.txt"
grep -q "extractDrums" "$work/cases.txt" || { echo "audiotomidi: could not lift the test signals"; exit 1; }
{
  echo "import Foundation"
  echo "var passed = 0, failed: [String] = []"
  echo "func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }"
  cat "$work/cases.txt"
  echo 'print("audiotomidi: \(passed) passed, \(failed.count) failed")'
  echo 'for f in failed { print("  FAIL " + f) }'
  echo 'if !failed.isEmpty { exit(1) }'
} > "$work/main.swift"
"$swiftc" -O "$here/../cpu/vdsp_shim.swift" "$work/fft.swift" "$work/a2m.swift" "$app/Engine/DrumOnsetClassifier.swift" "$work/main.swift" -o "$work/a2m"
"$work/a2m"
