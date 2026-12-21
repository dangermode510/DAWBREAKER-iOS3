#!/bin/sh
# Clock sync with hardware on Linux (no Xcode): the incoming clock's tempo and beat, the playhead
# lock against fast, slow and jittery clocks, the start, the cycle, MIDI clock while stopped and
# the audio sync pulse (Model/ClockSync.swift), checked by the same Tests/ClockSyncSelfTest.swift
# the iPad runs. Usage: tools/clocksync/check.sh [swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
# The iPad-only half of the self-test file (the engine) needs the app: keep the pure enum.
sed '/^@MainActor extension SelfTest/,$d' "$APP/Tests/ClockSyncSelfTest.swift" > "$OUT/selftest.swift"
# Sync Pulse's settings type lives with the other project settings.
{ echo "import Foundation"; awk '/^struct SyncPulse/,/^}/' "$APP/Model/Settings.swift"; } > "$OUT/syncpulse.swift"
"$SWIFTC" -O "$APP/Model/ClockSync.swift" "$OUT/syncpulse.swift" "$OUT/selftest.swift" "$here/main.swift" -o "$OUT/clocksync"
"$OUT/clocksync"
