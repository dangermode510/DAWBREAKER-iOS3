#!/bin/sh
# Track stacks opening and closing on Linux (no Xcode), Model/StackFold.swift:
#   rules  R STACK FOLD: the subtracks move as one block from behind the main (every row the same
#          offset, drawn only under the main and above the block's bottom, the block's bottom on
#          the laid-out bottom), which rows stay drawn while a stack moves (not a closed stack
#          inside it), each row's place in the block;
#   source the header's fold key is a flat key with a thin arrow that turns down when open (no
#          raised face), the mixer and the track menu go
#          through Session.foldStack, headers and lanes draw StackFoldRow, the Tracks area lets
#          the stack's spring through its no-animation transaction;
#   CPU    foldRows + foldPlaces on a 1,000-track song with a 200-track stack moving, percent of
#          one core if done every frame at 120 Hz (it runs once per press, not per frame).
# Usage: tools/stackfold/check.sh [path/to/swiftc]   (Swift 6.0.3 / 6.1.2 work)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
fail=0

# Source rules.
src() { grep -q -- "$2" "$app/$1" || { echo "  FAIL $3"; fail=1; }; }
nosrc() { if grep -q -- "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
src UI/TracksHeaderRow.swift "StackFoldKey(mainID: track.id" "the stack main's header must show the fold key"
src UI/StackFoldViews.swift "FolderChevron(open: turned ?? open" "the fold key must draw the folders' thin arrow, turning on the stack's spring"
src UI/Motion.swift "rotationEffect(.degrees(open ? 90 : 0))" "the arrow must turn down when the stack is open"
nosrc UI/StackFoldViews.swift "neuKey(" "the fold key must be flat (no raised face)"
src UI/MixerFolderRail.swift "StackFoldArrow(open: !collapsed" "the mixer's folder key must draw the same arrow"
src UI/MixerFolderRail.swift "Motion.foldStack(session, mainID)" "the mixer's folder key must go through foldStack"
src UI/TracksMenus.swift "Motion.foldStack(session, track.id)" "Expand / Collapse Stack must go through foldStack"
n=$(grep -c "StackFoldRow(place: place" "$app/UI/TracksAreaView.swift" || true)
[ "$n" -ge 4 ] || { echo "  FAIL headers, lanes and both automation rows must draw StackFoldRow (found $n)"; fail=1; }
n=$(grep -c "ForEach(fold.rows)" "$app/UI/TracksAreaView.swift" || true)
[ "$n" -ge 2 ] || { echo "  FAIL headers and lanes must both draw foldArrangeRows (found $n)"; fail=1; }
src UI/TracksAreaView.swift "if !Motion.isStackFold(t) { t.animation = nil" "the Tracks area must let the stack's spring through"
src UI/Motion.swift "dampingFraction: 1)" "the stack fold spring must not overshoot"
nosrc UI/StackFoldViews.swift "\.animation(" "the fold glyph must animate explicitly (the Tracks area drops implicit animations)"

{
  echo "import Foundation"
  echo "enum TrackKind { case midi, audio, bus }"
  awk '/^enum TrackStackKind/,/^}/' "$app/Model/TrackStacks.swift"
  cat <<'SWIFT'
struct Track: Identifiable, Equatable {
    var id = UUID(); var name: String; var kind: TrackKind
    var stackKind: TrackStackKind? = nil; var stackParentID: UUID? = nil; var stackCollapsed = false
    var laneHeight: Double = 80
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
    var isStackMain: Bool { stackKind != nil }
}
struct Project { var tracks: [Track] = [] }
extension Project {
SWIFT
  awk '/^    func stackAncestorIDs\(of id: UUID\)/,/^    }/' "$app/Model/TrackStacks.swift"
  awk '/^    var arrangeTracks: \[Track\] \{/,/^    }/' "$app/Model/TrackStacks.swift"
  echo "}"
  awk '/^enum MotionSpec /,/^}/' "$app/UI/Motion.swift"
  sed '1,2d' "$app/Model/StackFold.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = StackFoldSelfTest.failures()
for x in f { print("  FAIL " + x) }
print("R STACK FOLD: \(f.isEmpty ? "pass" : "FAIL")")

// CPU: 1,000 tracks, a 200-track stack (with a 20-track stack inside it) closing.
var p = Project()
var main = Track(name: "MAIN", kind: .bus); main.stackKind = .summing; main.stackCollapsed = true
var inner = Track(name: "INNER", kind: .bus); inner.stackKind = .folder; inner.stackParentID = main.id
p.tracks.append(main); p.tracks.append(inner)
for i in 0..<20 { var t = Track(name: "I\(i)", kind: .midi); t.stackParentID = inner.id; p.tracks.append(t) }
for i in 0..<178 { var t = Track(name: "S\(i)", kind: .midi); t.stackParentID = main.id; p.tracks.append(t) }
for i in 0..<800 { p.tracks.append(Track(name: "T\(i)", kind: .audio)) }
let moving: Set<UUID> = [main.id]
var sink = 0
let runs = 200
let t0 = Date()
for _ in 0..<runs {
    let lineage = p.foldLineage(moving: moving)
    let rows = p.foldRows(moving: moving, lineage: lineage)
    sink &+= p.foldPlaces(rows: rows, moving: moving, lineage: lineage) { $0.laneHeight + 2 }.count
}
let each = Date().timeIntervalSince(t0) / Double(runs)
print(String(format: "  one press on 1,000 tracks: %.2f ms (%d rows placed)", each * 1000, sink / runs))
print(String(format: "  if it ran every frame at 120 Hz: %.1f %% of one core (it runs once per press)", each * 120 * 100))
// For scale: the Tracks area already works out its rows (arrangeTracks) on every redraw.
let t1 = Date()
for _ in 0..<runs { sink &+= p.arrangeTracks.count }
let base = Date().timeIntervalSince(t1) / Double(runs)
print(String(format: "  arrangeTracks on the same song (every redraw already): %.2f ms", base * 1000))
if each > 2 * base { print("  FAIL a moving stack must cost no more than twice the rows the area already works out"); exit(1) }
if !f.isEmpty { exit(1) }
SWIFT
if "$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/fold" 2> "$work/build.log"; then
  "$work/fold" || fail=1
else
  cat "$work/build.log"; fail=1
fi
rm -rf "$work"
[ $fail -eq 0 ] && echo "tools/stackfold: pass" || { echo "tools/stackfold: FAIL"; exit 1; }
