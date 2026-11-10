#!/bin/sh
# Learn MIDI's pure rules on Linux (no Xcode): Model/MIDILearn.swift with a stand-in
# AutomationTarget, checked by main.swift. Usage: tools/midilearn/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
APP="$here/../../DAWBREAKER.swiftpm"
SWIFTC=${1:-swiftc}
OUT=$(mktemp -d)
cat > "$OUT/stub.swift" <<'S'
import Foundation
enum AutomationTarget: Codable, Hashable { case volume, pan }
S
"$SWIFTC" "$APP/Model/MIDILearn.swift" "$APP/Engine/NoteName.swift" "$OUT/stub.swift" "$here/main.swift" -o "$OUT/midilearn"
"$OUT/midilearn"
