#!/bin/sh
# The mixer's Console E knob tapers (Model/ConsoleEKnobTaper.swift) on Linux (no Xcode): the LPF
# is OUT fully right and turns high to low to the left (22 kHz next, 3 kHz fully left), the HPF keeps OUT then
# 16 Hz up, every knob round-trips. Runs the R CONSOLE E LPF self-test lines.
# Usage: tools/consoleelpf/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
"$SWIFTC" -O -module-name ConsoleELPF "$APP/Model/ConsoleEKnobTaper.swift" "$APP/Stock/ConsoleE/CEConsoleParameters.swift" \
  "$APP/Tests/ConsoleEKnobTaperSelfTest.swift" "$here/main.swift" -o "$OUT/consoleelpf"
"$OUT/consoleelpf"
