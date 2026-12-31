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
has "$tracks" 'return session.arrangementSnapReadout' "the toolbar must show the snap's name and zoom value (Line 1/16)"
absent "$tracks" 'EditorToolbarSection("Files")' "redundant Files toolbar section was restored"
absent "$tracks" '@State private var showImporter' "unused Files-button importer remains"
absent "$scale" 'toggle(icon: "pianokeys"' "duplicated White key was restored"
absent "$scale" 'toggle(icon: "nosign"' "duplicated Reject key was restored"
has "$scale" 'Toggle("Map to White"' "White must remain in the key and scale menu"
has "$scale" 'Toggle("Reject Out"' "Reject must remain in the key and scale menu"
roll="$app/Editors/RollNoteGrid.swift"; ae="$app/Editors/AudioEditorView.swift"
# R SNAP MODES: one organised snap list everywhere; Main in both editors; Cell places at the cell start.
has "$kit" 'v.menuLabel' "the shared snap menu must expose the approved Smart and Smart Fine names"
has "$app/Model/Session+Notes.swift" 'rollSnapValue == .none ? rollLineBeats : rollSnapBeats' "fine editor command snap must not be mistaken for off"
has "$roll" 'session.rollSnapValue == .none ? lineStep : snapStep' "fine paint snap must not be mistaken for off"
has "$kit" 'ForEach(SnapValue.menuGroups)' "the snap menu must be built from the organised groups"
[ "$(cat "$ae" "$app/Editors/PianoRollView.swift" | grep -c 'SnapMenuItems(selection: .*includeMain: true')" -eq 2 ] || { echo "FAIL the piano roll and the audio editor must offer Main"; exit 1; }
has "$app/Model/Session+Regions.swift" 'arrangeSnap.place(beat, grid: arrangementSnapBeats)' "Tracks snapping must go through SnapValue.place (Cell)"
has "$app/Model/AudioEditing.swift" 'audioSnapValue.place(beat' "audio editor snapping must go through SnapValue.place (Cell)"
has "$roll" 'snap: session.rollSnapValue, grab: moveGrabBeat' "piano roll moves must follow Cell"
has "$app/Model/Session+Record.swift" 'InputQuantize.start(open.beat, grid: grid)' "recorded MIDI must follow Input Quantize"
# R SNAP GRID: every window draws its grid at its own snap.
ruler="$app/UI/TracksRuler.swift"; roll="$app/Editors/RollNoteGrid.swift"; ae="$app/Editors/AudioEditorView.swift"
python3 - "$tracks" <<'PYGRID'
import re, sys
source = open(sys.argv[1]).read()
# Both real foreground/background grid passes draw the extended map at the same
# live zoom and snap. No independently calculated backdrop grid.
calls = re.findall(r"GridView\(map: ArrangementBackdropGeometry\.drawingMap\(live, leading: backdropLeading\),\s*beatsPerBar: bpb, snap: session\.arrangeSnap\)", source)
assert len(calls) == 2, "Both Tracks grids must follow live Tracks snap and exact viewport translation"
PYGRID
has "$tracks" 'RulerView(map: live, beatsPerBar: bpb, snap: session.arrangeSnap' "Tracks ruler must follow the Tracks snap"
[ "$(grep -c 'SnapGrid.drawStep(snap,' "$ruler")" -eq 2 ] || { echo "FAIL ruler and lane grid must draw at the snap"; exit 1; }
has "$roll" 'SnapGrid.drawStep(snapBeats: snapStep' "piano roll grid must draw at the roll's snap"
has "$ae" 'SnapGrid.drawStep(model.snap.resolved(main: mainSnap),' "audio editor grid must draw at its snap (Main resolved)"
has "$ae" 'SnapGrid.drawStep(session.audioSnapValue,' "audio editor ruler must draw at its snap (Main resolved)"
absent "$roll" 'b += drawStep' "roll grid lines must be whole multiples (triplets drift)"
# R ZOOM LANES: the lanes and headers take the scroll page as a value, so every zoom step
# rebuilds them (a closure that only read the box kept clips at the old zoom under the cursor).
has "$tracks" 'pagedArea(fit, page: page)' "the Tracks area must hand the page to the lanes"
python3 - "$tracks" <<'PYPAGE'
import re,sys
source=open(sys.argv[1]).read()
assert re.search(r"lanes\(size: CGSize\(width: max\(0, geo\.size\.width - headerWidth - 8\), height: geo\.size\.height\),\s*fit: fit, page: page,\s*backdropLeading: ArrangementBackdropGeometry\.leading\(side: coveredLeading, header: headerWidth \+ 8\),\s*backdropBottom: coveredBottom\)",source), "Tracks lanes must use the same page value and original visible viewport"
PYPAGE
[ "$(grep -c 'arrangeScroll.page.value' "$tracks")" -eq 0 ] || { echo "FAIL the Tracks area must not read the page box inside its lanes"; exit 1; }

if command -v swiftc >/dev/null; then
    for f in "$tracks" "$scale" "$kit"; do swiftc -frontend -parse "$f"; done
    {
        echo 'import Foundation'
        awk '/^enum ZoomGrid/,/^}/' "$snap"
        awk '/^enum SnapValue/,/^}/' "$snap"
        awk '/^enum SnapGrid/,/^}/' "$snap"
        awk '/^enum InputQuantize/,/^}/' "$snap"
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
check(SnapValue.cell.beats(beatsPerBar: 4, lineBeats: 1) == 1, "Cell is the zoom line's size")
// Line goes to the nearest line, Cell to the start of the cell the beat falls in.
check(SnapValue.line.place(2.4, grid: 1) == 2 && SnapValue.line.place(2.6, grid: 1) == 3, "Line: nearest line")
check(SnapValue.cell.place(2.4, grid: 1) == 2 && SnapValue.cell.place(2.99, grid: 1) == 2, "Cell: start of the cell")
check(SnapValue.cell.place(3, grid: 1) == 3 && SnapValue.cell.place(0.75, grid: 0.25) == 0.75, "Cell: a beat on a line stays on it")
check(SnapValue.cell.place(-0.3, grid: 1) == 0 && SnapValue.line.place(-0.3, grid: 1) == 0, "never before the song start")
check(SnapValue.step.place(1.13, grid: 0.25) == 1.25, "fixed snaps take the nearest line")
// Moves: Line rounds the drag; Cell counts the cells the finger crossed.
check(SnapValue.line.shift(drag: 0.6, grab: 2.9, grid: 1) == 1 && SnapValue.line.shift(drag: 0.4, grab: 2.9, grid: 1) == 0, "Line move rounds")
check(SnapValue.cell.shift(drag: 0.2, grab: 2.9, grid: 1) == 1, "Cell move jumps as the finger enters the next cell")
check(SnapValue.cell.shift(drag: 0.8, grab: 2.1, grid: 1) == 0, "Cell move stays while the finger is in its cell")
check(SnapValue.cell.shift(drag: -0.2, grab: 2.1, grid: 1) == -1, "Cell move left as the finger crosses the line")
// Main resolves to the Tracks snap; chips read the value.
check(SnapValue.main.resolved(main: .beat) == .beat && SnapValue.main.resolved(main: .main) == .line && SnapValue.step.resolved(main: .bar) == .step, "Main follows the Tracks snap")
check(SnapValue.main.chip(resolved: .beat, beatsPerBar: 4, lineBeats: 0.25) == "Main Beat", "Main chip names the value")
check(SnapValue.main.chip(resolved: .line, beatsPerBar: 4, lineBeats: 0.25) == "Main 1/16", "Main chip on Line shows the zoom value")
check(SnapValue.line.readout(beatsPerBar: 4, lineBeats: 0.25) == "Smart 1/16" && SnapValue.cell.readout(beatsPerBar: 4, lineBeats: 4) == "Cell Bar", "Line / Cell readouts")
check(SnapValue.halfStep.readout(beatsPerBar: 4, lineBeats: 1) == "1/2 step", "fixed readout is its name")
// Input Quantize: only fixed values quantize; lengths are the caller's.
check(SnapValue.step.inputQuantizeBeats(beatsPerBar: 4) == 0.25 && SnapValue.bar.inputQuantizeBeats(beatsPerBar: 3) == 3, "fixed snaps quantize input")
check([SnapValue.line, .smartFine, .cell, .none, .main].allSatisfy { $0.inputQuantizeBeats(beatsPerBar: 4) == nil }, "Line / Cell / (none) / Main keep played timing")
check(InputQuantize.start(1.13, grid: 0.25) == 1.25 && InputQuantize.start(1.13, grid: nil) == 1.13 && InputQuantize.start(-0.05, grid: 0.25) == 0, "Input Quantize start")
// The menu: every value once, every length once, each section fine to coarse.
let listed = SnapValue.adaptive + SnapValue.menuGroups.flatMap(\.values)
check(Set(listed).count == listed.count && Set(listed + [.main]) == Set(SnapValue.allCases), "every snap listed exactly once")
let lengths = SnapValue.menuGroups.flatMap(\.values).filter { $0.rawValue != "twoBars" && $0.rawValue != "fourBars" }.map { $0.beats(beatsPerBar: 4, lineBeats: 1) }
check(Set(lengths).count == lengths.count, "no two snaps have the same length")
check(SnapValue.menuGroups.allSatisfy { g in zip(g.values, g.values.dropFirst()).allSatisfy { $0.beats(beatsPerBar: 4, lineBeats: 1) < $1.beats(beatsPerBar: 4, lineBeats: 1) } }, "each section runs fine to coarse")
check(SnapValue.step.beats(beatsPerBar: 4, lineBeats: 0.25) == 0.25, "fixed Step")
check(SnapValue.step.beats(beatsPerBar: 4, lineBeats: 4) == 0.25, "fixed Step stays fixed")
// Restore the two approved adaptive choices without repurposing a saved Cell selection.
check(SnapValue.line.rawValue == "line" && SnapValue.cell.rawValue == "cell", "legacy snap IDs stay stable")
check(SnapValue.line.menuLabel == "Smart (Zoom)" && SnapValue.smartFine.menuLabel == "Smart Fine (Zoom)", "both named adaptive modes")
check(SnapValue.smartFine.followsZoom && !SnapValue.smartFine.isFixed, "Fine is adaptive, not fixed quantize")
check(SnapValue.smartFine.beats(beatsPerBar: 4, lineBeats: 0.25) == 0.125
      && SnapValue.smartFine.readout(beatsPerBar: 4, lineBeats: 0.25) == "Fine 1/32", "Fine starts at 1/32 when Smart is 1/16")
check(SnapValue.smartFine.beats(beatsPerBar: 4, lineBeats: 8) == 2, "Fine halves the capped Smart bar at wide zoom")
check(SnapValue.smartFine.place(2.35, grid: 0.125) == 2.375 && SnapValue.cell.place(2.35, grid: 0.25) == 2.25, "Fine nearest line differs from Cell")
check(SnapValue.smartFine.shift(drag: 0.1, grab: 2.1, grid: 0.125) == 0.125, "Fine moves one fine step")
check(SnapValue.main.resolved(main: .smartFine) == .smartFine && SnapValue.main.chip(resolved: .smartFine, beatsPerBar: 4, lineBeats: 0.25) == "Main 1/32", "Main inherits Fine")
let encodedFine = try JSONEncoder().encode(SnapValue.smartFine)
check(try JSONDecoder().decode(SnapValue.self, from: encodedFine) == .smartFine, "Fine persists across recall")
for z in ppb {
    let line = ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: bpb)
    check(SnapValue.smartFine.beats(beatsPerBar: bpb, lineBeats: line) == min(line,bpb) / 2, "Fine halves Smart at zoom \(z)")
}
// Grid lines follow the snap.
func grid(_ v: SnapValue, _ ppb: Double) -> Double { SnapGrid.drawStep(v, pointsPerBeat: ppb, beatsPerBar: bpb) }
for z in ppb { check(grid(.line, z) == ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: bpb), "Smart keeps the zoom grid at \(z)") }
for meter in [1.5, 3.0, 4.0, 5.0, 7.0] {
    for z in ppb + [56.0] {
        for mode in [SnapValue.line, .smartFine, .cell, .step, .thirdBeat, .none] {
            let line = ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: meter)
            let snap = mode.beats(beatsPerBar: meter, lineBeats: line)
            // Arrangement's convenience helper vs the piano roll's resolved-snap helper.
            let tracks = SnapGrid.drawStep(mode, pointsPerBeat: z, beatsPerBar: meter)
            let roll = SnapGrid.drawStep(snapBeats: snap, lineBeats: line, pointsPerBeat: z, beatsPerBar: meter)
            check(tracks == roll, "same grid in arrangement and piano roll at meter \(meter), zoom \(z), \(mode)")
            if mode == .smartFine && snap * z >= SnapGrid.minimumSpacing {
                check(tracks == snap && roll == snap, "both visible Fine grids exactly match snapping")
            }
        }
    }
}
for z in [8.0, 16, 30, 56, 60, 120, 240, 480, 2000] { check(grid(.smartFine, z) == grid(.line,z) / 2, "Fine draws half-grid when visible at \(z)") }
for z in [56.0, 60.0] {
    let line = ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: bpb)
    let fine = SnapValue.smartFine.beats(beatsPerBar: bpb, lineBeats: line)
    let roll = SnapGrid.drawStep(snapBeats: fine, lineBeats: line, pointsPerBeat: z, beatsPerBar: bpb)
    check(line == 0.25 && fine == 0.125 && grid(.smartFine, z) == fine && roll == fine, "Smart Fine visibly draws every 1/32 at \(z) points/beat")
}
for z in ppb { check(grid(.none, z) == ZoomGrid.lineBeats(pointsPerBeat: z, beatsPerBar: bpb), "None keeps the zoom grid at \(z)") }
check(grid(.quarterStep, 240) == 1.0 / 16, "1/4 step draws sixteenth-beat lines")
check(grid(.sixthStep, 480) == 1.0 / 24, "1/6 step draws its lines")
check(grid(.thirdBeat, 60) == 1.0 / 3, "1/3 beat draws triplet lines")
check(grid(.sixthBeat, 60) == 1.0 / 6, "1/6 beat draws its lines")
check(grid(.halfStep, 120) == 0.125, "1/2 step draws its lines")
check(grid(.beat, 480) == 1, "Beat hides the finer lines when zoomed in")
check(grid(.bar, 480) == 4, "Bar draws only bar lines")
check(grid(.fourBars, 60) == 4, "4 bars still draws every bar")
check(grid(.cell, 60) == ZoomGrid.lineBeats(pointsPerBeat: 60, beatsPerBar: bpb), "Cell draws the zoom grid")
check(grid(.sixthStep, 16) == ZoomGrid.lineBeats(pointsPerBeat: 16, beatsPerBar: bpb), "too fine to draw falls back to the zoom grid")
check(grid(.bar, 1) == ZoomGrid.lineBeats(pointsPerBeat: 1, beatsPerBar: bpb), "bars under 6 pt fall back to the zoom grid")
check(grid(.bar, 2) == 8, "zoomed out to 2-bar lines, Bar keeps them")
var closer = true
var last = Double.infinity
for v in [SnapValue.bar, .beat, .halfBeat, .thirdBeat, .sixthBeat, .halfStep, .thirdStep, .quarterStep, .sixthStep] {
    let g = grid(v, 2000); if g >= last { closer = false }; last = g
}
check(closer, "every finer snap draws closer lines")
// Triplet lines land on every beat (drawn as whole multiples).
check((0..<300).allSatisfy { i in let b = Double(i) * grid(.thirdBeat, 60); return i % 3 != 0 || abs(b - b.rounded()) < 1e-9 }, "triplet lines land on beats")
print("Snap modes (Main / Line / Cell / none / fixed), zoom logic, snap grid, Input Quantize: pass")
SWIFT
    } > "$work/main.swift"
    swiftc "$work/main.swift" -o "$work/snaptest"
    "$work/snaptest"
fi
echo "Toolbar and adaptive snap source checks: pass"
