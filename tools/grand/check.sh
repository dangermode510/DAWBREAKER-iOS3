#!/bin/sh
# R GRAND: the modelled grand piano measured against a concert grand (Engine/Kit/GrandDSP.swift),
# on Linux, no Xcode: partial stretch, tuning, decay per register, two-stage decay, beating
# unisons, hammer brightness with velocity, weak bass fundamentals, dampers, pedal resonance,
# every knob audible, levels, CPU of an 8-note chord.
# Usage: tools/grand/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
# Listening renders: GRAND_LISTEN=<dir> also writes the WAV takes there (tools/grand/render.swift).
set -e
here=$(cd "$(dirname "$0")" && pwd)
work=$(mktemp -d)
echo 'import Foundation
if let dir = ProcessInfo.processInfo.environment["GRAND_LISTEN"] { GrandRender.listening(into: dir) }
GrandCheck.run()' > "$work/main.swift"
GRAND_MAIN="$work/main.swift" SWIFTC=${1:-${SWIFTC:-swiftc}} sh "$here/build.sh" "$here/render.swift" "$here/check.swift" -o "$work/check" 2>&1 | grep -E "error|GrandDSP.*warning" || true
"$work/check"
status=$?
rm -rf "$work"
exit $status
