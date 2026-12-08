#!/bin/sh
# Control surfaces on Linux (no Xcode): the models, the protocols' decoders and encoders, and the
# MIDI-thread router, checked by the same Tests/ControlSurfacesSelfTest.swift the iPad runs, plus
# what the MIDI thread and a frame cost. Usage: tools/controlsurfaces/check.sh [swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
# The iPad-only half of the self-test file (a whole session) needs the app: keep the pure enum.
sed '/^@MainActor extension SelfTest/,$d' "$APP/Tests/ControlSurfacesSelfTest.swift" > "$OUT/selftest.swift"
"$SWIFTC" -O "$APP/Model/ControlSurfaces.swift" "$APP/Model/SurfaceCodecs.swift" "$APP/Model/SurfaceEncoder.swift" \
  "$APP/Engine/MIDIByteParser.swift" "$APP/Engine/ControlSurfaceIO.swift" "$OUT/selftest.swift" "$here/main.swift" -o "$OUT/controlsurfaces"
"$OUT/controlsurfaces"
