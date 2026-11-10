#!/bin/sh
# MIDI FX on Linux (no Xcode), with the real engine (built as tools/dspsession builds it):
# Record MIDI to Track Here (the live input through the MIDI FX up to the record point is the
# take; the regions join the chain after it), recording at the input when no point is set,
# REMAP (Logic's Modifier), and every built-in MIDI FX's CPU, percent of one core, on a busy
# stream (an 8-note chord every beat plus a controller sweep). Usage: SWIFTC=path/to/swiftc tools/midifx/check.sh
set -e
here=$(cd "$(dirname "$0")" && pwd)
MAIN="$here/main.swift" exec sh "$here/../dspsession/check.sh"
