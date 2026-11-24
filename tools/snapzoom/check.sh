#!/bin/sh
# Zoom-adaptive arrangement snapping and toolbar cleanup.
# Compile only the pure zoom/snap rules; check the SwiftUI bindings from source.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
snap="$app/Model/Snap.swift"
tracks="$app/UI/TracksAreaView.swift"
scale="$app/UI/ScaleSnapControls.swift"
kit="$app/UI/AnalogKit.swift"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
has() { grep -Fq "$2" "$1" || { echo "FAIL $3"; exit 1; }; }
absent() { if grep -Fq "$2" "$1"; then echo "FAIL $3"; exit 1; fi; }

has "$tracks" 'Watching(session.arrangeScroll)' "Snap readout must follow live arrangement zoom"
has "$tracks" 'session.arrangementSnapReadout' "Snap label must show the current zoom division"
has "$tracks" 'case .line: return "Smart "' "Smart mode must be explicit in the toolbar"
has "$tracks" 'case .cell: return "Fine "' "Fine mode must be explicit in the toolbar"
absent "$tracks" 'EditorToolbarSection("Files")' "redundant Files toolbar section was restored"
absent "$tracks" '@State private var showImporter' "unused Files-button importer remains"
absent "$scale" 'toggle(icon: "pianokeys"' "duplicated White key was restored"
absent "$scale" 'toggle(icon: "nosign"' "duplicated Reject key was restored"
has "$scale" 'Toggle("Map to White"' "White must remain in the key and scale menu"
has "$scale" 'Toggle("Reject Out"' "Reject must remain in the key and scale menu"
has "$kit" 'case .line: name = "Smart (Zoom)"' "Smart snap option missing"
has "$kit" 'case .cell: name = "Smart Fine (Zoom)"' "Smart Fine snap option missing"

if command -v swiftc >/dev/null; then
    for f in "$tracks" "$scale" "$kit"; do swiftc -frontend -parse "$f"; done
    {
        echo 'import Foundation'
        awk '/^enum ZoomGrid/,/^}/' "$snap"
        awk '/^enum SnapValue/,/^}/' "$snap"
        cat <<'SWIFT'
func check(_ value: Bool, _ name: String) {
    if !value { fputs("FAIL " + name + "\n", stderr); exit(1) }
}
let bpb = 4.0
let ppb = [2.0, 5, 8, 16, 30, 60, 120, 240, 480, 2000]
let values = ppb.map { ZoomGrid.label(SnapValue.line.beats(beatsPerBar: bpb,
                         lineBeats: ZoomGrid.lineBeats(pointsPerBeat: $0, beatsPerBar: bpb)),
                         beatsPerBar: bpb) }
check(values == ["Bar", "Bar", "1/2", "1/4", "1/8", "1/16",
                 "1/32", "1/64", "1/128", "1/128 beat"], "smart zoom divisions")
check(SnapValue.cell.beats(beatsPerBar: 4, lineBeats: 1) == 0.5, "fine = half-line")
check(SnapValue.step.beats(beatsPerBar: 4, lineBeats: 0.25) == 0.25, "fixed Step")
check(SnapValue.step.beats(beatsPerBar: 4, lineBeats: 4) == 0.25, "fixed Step stays fixed")
print("Smart snap zoom logic: pass")
SWIFT
    } > "$work/main.swift"
    swiftc "$work/main.swift" -o "$work/snaptest"
    "$work/snaptest"
fi
echo "Toolbar and adaptive snap source checks: pass"
