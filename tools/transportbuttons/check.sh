#!/bin/sh
# A keyboard's transport buttons on Linux (no Xcode): the map (Model/TransportButtons.swift), the
# byte parser's SysEx (Engine/MIDIByteParser.swift) and the MIDI-thread router, checked by the
# same Tests/TransportButtonsSelfTest.swift the iPad runs. Usage: tools/transportbuttons/check.sh [swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
# The iPad-only half of the self-test file (a whole session) needs the app: keep the pure enum.
sed '/^@MainActor extension SelfTest/,$d' "$APP/Tests/TransportButtonsSelfTest.swift" > "$OUT/selftest.swift"
"$SWIFTC" -O "$APP/Model/TransportButtons.swift" "$APP/Engine/MIDIByteParser.swift" "$APP/Engine/TransportButtonRouter.swift" \
  "$APP/Engine/NoteName.swift" "$OUT/selftest.swift" "$here/main.swift" -o "$OUT/transportbuttons"
"$OUT/transportbuttons"
