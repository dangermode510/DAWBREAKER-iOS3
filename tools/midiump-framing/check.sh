#!/usr/bin/env bash
set -euo pipefail
ROOT=$(cd "$(dirname "$0")/../.." && pwd)
TMP=$(mktemp -d)
trap 'rm -rf "$TMP"' EXIT
swiftc -O "$ROOT/DAWBREAKER.swiftpm/Engine/MIDIByteParser.swift" "$ROOT/DAWBREAKER.swiftpm/Engine/MIDIUMPFraming.swift" "$ROOT/tools/midiump-framing/main.swift" -o "$TMP/framing"
"$TMP/framing"
