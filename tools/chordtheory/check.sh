#!/bin/sh
# Shared chord theory and existing MIDI compatibility; the retired suggestions aren't compiled.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
python3 "$here/source_check.py" "$app"
{
  echo 'import Foundation'
  awk '/^struct MusicalKey: /,/^}/' "$app/Model/Project.swift"
  awk '/^struct MidiNote: /,/^}/' "$app/Model/Regions.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var pass = 0, failures: [String] = []
ChordTheorySelfTest.run { ok, message in
    if ok { pass += 1 } else { failures.append(message) }
}
print("shared chord theory: \(pass) passed, \(failures.count) failed")
for message in failures { print("FAIL: \(message)") }
if !failures.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$app/Model/Scales.swift" "$app/Model/ChordTheory.swift" "$app/Tests/ChordTheorySelfTest.swift" \
  "$work/model.swift" "$work/main.swift" -o "$work/chordtheory"
"$work/chordtheory"
# Syntax check the application entry points and the actual project round-trip diagnostics.
"$swiftc" -frontend -parse "$app/Editors/RollNoteGrid.swift" "$app/Model/Session.swift" \
  "$app/Model/Settings.swift" "$app/UI/SettingsWindow.swift" "$app/Tests/SelfTest.swift" \
  "$app/Tests/ChordToolsSessionSelfTest.swift"
