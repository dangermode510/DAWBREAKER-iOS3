#!/bin/sh
# The Projects deck's J37 tape (Engine/J37TapeDSP.swift, Model/DeckTape.swift), measured: OFF plays the
# tape bit for bit, ON keeps the level, SAT / FORMULA / SPEED / TRACKS / NOISE / WOW / FLUTTER / the echo
# (LEVEL, DELAY L / R, LINK, SYNC, MODE, FDBK) each do what they say, MIX, the deck's key rules, the
# settings round trip, and the CPU. Compiles on Linux, no Xcode.
# Usage: tools/j37deck/check.sh [path/to/swiftc] (Swift 6.0.3 works).
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cp "$here/audit.swift" "$work/main.swift"
"$swiftc" -O -wmo -swift-version 5 -module-name J37DeckCheck -o "$work/check" "$work/main.swift" \
    "$app/Engine/J37TapeParams.swift" "$app/Engine/J37TapeDSP.swift" "$app/Model/DeckTape.swift"
"$work/check"
