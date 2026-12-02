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
# R SNAP GRID: every window draws its grid at its own snap.
ruler="$app/UI/TracksRuler.swift"; roll="$app/Editors/RollNoteGrid.swift"; ae="$app/Editors/AudioEditorView.swift"
has "$tracks" 'GridView(map: live, beatsPerBar: bpb, snap: session.arrangeSnap)' "Tracks grid must follow the Tracks snap"
has "$tracks" 'RulerView(map: live, beatsPerBar: bpb, snap: session.arrangeSnap' "Tracks ruler must follow the Tracks snap"
[ "$(grep -c 'SnapGrid.drawStep(snap,' "$ruler")" -eq 2 ] || { echo "FAIL ruler and lane grid must draw at the snap"; exit 1; }
has "$roll" 'SnapGrid.drawStep(snapBeats: snapStep' "piano roll grid must draw at the roll's snap"
[ "$(grep -c 'SnapGrid.drawStep(model.snap,' "$ae")" -eq 2 ] || { echo "FAIL audio editor grid and ruler must draw at its snap"; exit 1; }
absent "$roll" 'b += drawStep' "roll grid lines must be whole multiples (triplets drift)"
# R ZOOM LANES: the lanes and headers take the scroll page as a value, so every zoom step
# rebuilds them (a closure that only read the box kept clips at the old zoom under the cursor).
has "$tracks" 'pagedArea(fit, page: page)' "the Tracks area must hand the page to the lanes"
has "$tracks" 'lanes(size: CGSize(width: geo.size.width - headerWidth - 8, height: geo.size.height), fit: fit, page: page)' "the lanes must be built from the page value"
[ "$(grep -c 'arrangeScroll.page.value' "$tracks")" -eq 0 ] || { echo "FAIL the Tracks area must not read the page box inside its lanes"; exit 1; }

if command -v swiftc >/dev/null; then
    for f in "$tracks" "$scale" "$kit"; do swiftc -frontend -parse "$f"; done
    {
        echo 'import Foundation'
        awk '/^enum ZoomGrid/,/^}/' "$snap"
        awk '/^enum SnapValue/,/^}/' "$snap"
        awk '/^enum SnapGrid/,/^}/' "$snap"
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
// Grid lines follow the snap.
func grid(_ v: SnapValue, _ ppb: Double) -> Double { SnapGrid.drawStep(v, pointsPerBeat: ppb, beatsPerBar: bpb) }
for z in ppb { check(grid(.line, z) == ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: bpb), "Smart keeps the zoom grid at \(z)") }
for z in ppb { check(grid(.none, z) == ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: bpb), "None keeps the zoom grid at \(z)") }
check(grid(.quarterStep, 240) == 1.0 / 16, "1/4 step draws sixteenth-beat lines")
check(grid(.sixthStep, 480) == 1.0 / 24, "1/6 step draws its lines")
check(grid(.thirdBeat, 60) == 1.0 / 3, "1/3 beat draws triplet lines")
check(grid(.sixthBeat, 60) == 1.0 / 6, "1/6 beat draws its lines")
check(grid(.halfStep, 120) == 0.125, "1/2 step draws its lines")
check(grid(.beat, 480) == 1, "Beat hides the finer lines when zoomed in")
check(grid(.bar, 480) == 4, "Bar draws only bar lines")
check(grid(.fourBars, 60) == 4, "4 bars still draws every bar")
check(grid(.cell, 60) == ZoomGrid.lineBeats(pointsPerBeat: 60, beatsPerBar: bpb) / 2, "Fine draws half lines")
check(grid(.sixthStep, 16) == ZoomGrid.lineBeats(pointsPerBeat: 16, beatsPerBar: bpb), "too fine to draw falls back to the zoom grid")
check(grid(.bar, 1) == ZoomGrid.lineBeats(pointsPerBeat: 1, beatsPerBar: bpb), "bars under 6 pt fall back to the zoom grid")
check(grid(.bar, 2) == 8, "zoomed out to 2-bar lines, Bar keeps them")
var closer = true
var last = Double.infinity
for v in [SnapValue.bar, .beat, .halfBeat, .thirdBeat, .quarterBeat, .sixthBeat, .halfStep, .thirdStep, .quarterStep, .sixthStep] {
    let g = grid(v, 2000); if g >= last { closer = false }; last = g
}
check(closer, "every finer snap draws closer lines")
// Triplet lines land on every beat (drawn as whole multiples).
check((0..<300).allSatisfy { i in let b = Double(i) * grid(.thirdBeat, 60); return i % 3 != 0 || abs(b - b.rounded()) < 1e-9 }, "triplet lines land on beats")
print("Smart snap zoom logic + snap grid: pass")
SWIFT
    } > "$work/main.swift"
    swiftc "$work/main.swift" -o "$work/snaptest"
    "$work/snaptest"
fi
echo "Toolbar and adaptive snap source checks: pass"
