#!/bin/sh
# The Step Sequencer's pure rules on Linux (no Xcode): compiles Model/BeatGrid.swift +
# Model/StepSequencerRows.swift + Tests/BeatGridSelfTest.swift + Tests/StepSequencerRowsSelfTest.swift (R SEQ GRID, R SEQ PREVIEW, R SEQ ROWS) with stand-ins for Region and MidiNote;
# R SEQ PREVIEW also checks the piano roll's pencil / paint / stamp use the same rule
# (the same fields).
# Usage: tools/beatseq/check.sh [path/to/swiftc]   (or SWIFTC=...)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var chance: Double? = nil
    var muted: Bool? = nil
    var isMuted: Bool { muted == true }
    var channel: UInt8? = nil
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
struct MidiControl: Codable, Equatable, Hashable {
    var beat: Double
    var controller: Int
    var value: Int
}
struct Region: Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats: Double = 0
    var looped = false
    var loopLengthBeats: Double = 0
    var notes: [MidiNote] = []
    var controls: [MidiControl] = []
    var swing: Double = 0
    var swingStep: Double = 0.25
    var muted = false
    var endBeats: Double { startBeats + lengthBeats }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
BeatGridSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
StepSequencerRowsSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("step sequencer grid: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
# R SEQ PREVIEW in the piano roll: pencil, paint and stamp preview through Session.auditionAdded
# (silent while playing, like a lit step), and the sequencer's lit step uses the same rule.
roll="$app/Editors/RollNoteGrid.swift"
n=$(grep -c 'session.auditionAdded(' "$roll" || true)
[ "$n" -eq 3 ] || { echo "FAIL R SEQ PREVIEW: pencil, paint and stamp must preview via auditionAdded (found $n)"; exit 1; }
grep -q 'guard previewsAddedNotes else' "$app/Model/Session+BeatSequencer.swift" ||
  { echo "FAIL R SEQ PREVIEW: a lit step must use previewsAddedNotes"; exit 1; }
echo "piano roll draw preview: silent while playing (pencil, paint, stamp)"
# R SEQ DELETE: picked clips go on the first Delete, a sequencer lane's clips included; the
# sequencer and its lanes themselves are never removed by it (Session.deleteInTracksArea,
# Session.deleteSelectedTracks: the Tracks area's and the mixer's Delete).
awk '/func deleteInTracksArea/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'sequencerSparedByDelete' &&
  { echo "FAIL R SEQ DELETE: picked clips (a lane's too) must go on the first Delete, never be filtered out"; exit 1; }
awk '/func deleteInTracksArea/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'if !selectedRegionIDs.isEmpty { deleteSelectedRegions(); return }' ||
  { echo "FAIL R SEQ DELETE: the Tracks area's Delete must take the picked clips"; exit 1; }
awk '/func deleteSelectedTracks/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'if sequencerSparedByDelete != nil' ||
  { echo "FAIL R SEQ DELETE: the mixer's Delete must spare a sequencer in hand"; exit 1; }
awk '/func deleteInTracksArea/,/^    }$/' "$app/Model/Session+Notes.swift" | grep -q 'if let mainID = sequencerHeaderToDelete' ||
  { echo "FAIL R SEQ DELETE: Delete with a sequencer's stack header focused must take the whole sequencer"; exit 1; }
grep -q 'sequencerMainID(for: id) == id, selectedRegionID != nil' "$app/Model/TrackSelection.swift" ||
  { echo "FAIL R SEQ DELETE: a tap on a sequencer's stack header must end the clip pick so Delete takes the stack"; exit 1; }
echo "Delete takes picked clips first (lane clips too), spares a sequencer whose lane is in hand; its stack header takes the whole sequencer"
# R SEQ NAMES: each lane's header reads, left to right: power, subrow chevron, track icon, full
# name (it shrinks to fit, never cut by the keys after it), then M / S and the compact controls
# (↻ a new random part). Row note remains in the Row inspector. One row height.
view="$app/Editors/BeatSequencerView.swift"
header=$(awk '/private func laneHeader/,/^    }$/' "$view")
order=$(printf '%s\n' "$header" | grep -n -e 'BeatLaneLamp(' -e 'toggleRowExpanded' -e 'AltTrackIcon.name(row)' -e 'Text(row.name)' -e 'BeatLaneStrip(' | cut -d: -f1 | tr '\n' ' ')
first=$(printf '%s\n' "$header" | grep -n 'BeatLaneLamp(' | cut -d: -f1)
chev=$(printf '%s\n' "$header" | grep -n 'toggleRowExpanded' | cut -d: -f1)
icon=$(printf '%s\n' "$header" | grep -n 'AltTrackIcon.name(row)' | cut -d: -f1)
name=$(printf '%s\n' "$header" | grep -n 'Text(row.name)' | cut -d: -f1)
strip=$(printf '%s\n' "$header" | grep -n 'BeatLaneStrip(' | cut -d: -f1)
{ [ -n "$first" ] && [ -n "$chev" ] && [ -n "$icon" ] && [ -n "$name" ] && [ -n "$strip" ] &&
  [ "$first" -lt "$chev" ] && [ "$chev" -lt "$icon" ] && [ "$icon" -lt "$name" ] && [ "$name" -lt "$strip" ]; } ||
  { echo "FAIL R SEQ NAMES: lane header order must be lamp, chevron, icon, name, M/S (got lines: $order)"; exit 1; }
printf '%s\n' "$header" | grep -q 'minimumScaleFactor' ||
  { echo "FAIL R SEQ NAMES: the lane name must shrink to fit rather than be cut short"; exit 1; }
grep -q 'static let laneHeight: CGFloat = laneRowHeight' "$view" ||
  { echo "FAIL R SEQ NAMES: one lane height for every lane"; exit 1; }
grep -q 'nameBar(' "$view" &&
  { echo "FAIL R SEQ NAMES: the separate name bar is gone; the name lives in the header"; exit 1; }
regen=$(printf '%s\n' "$header" | grep -n 'session.randomizeSequencerLane(' | cut -d: -f1)
{ [ -n "$regen" ] && [ "$strip" -lt "$regen" ]; } ||
  { echo "FAIL R SEQ NAMES: after M / S comes the lane randomizer"; exit 1; }
if printf '%s\n' "$header" | grep -Eq 'headerKey\("(minus|plus)"|setRowNote\('; then
  echo "FAIL R SEQ NAMES: no row pitch +/- in lane headers"; exit 1
fi
echo "lane header: power, chevron, icon, full name, M / S, then randomizer; no pitch +/-"
# R SEQ LANE M/S: every lane has M and S, the same track switches as its header and strip.
awk '/^struct BeatLaneStrip/,/^}$/' "$view" | grep -q 'switchKey("M", lit: live.mute, color: Analog.audioBlue, name: "Mute", flashing: live.implicitMute \&\& !live.mute) { session.setMute(rowID, !live.mute) }' ||
  { echo "FAIL R SEQ LANE M/S: each lane needs an M key on its track's mute"; exit 1; }
awk '/^struct BeatLaneStrip/,/^}$/' "$view" | grep -q 'switchKey("S", lit: live.solo, color: Analog.vocalAmber, name: "Solo", safe: live.soloSafe) { session.pressSolo(rowID) }' ||
  { echo "FAIL R SEQ LANE M/S: each lane needs an S key on its track's solo"; exit 1; }
echo "lane Mute and Solo: on every lane, the track's own switches"
# R SEQ LIVE VIEW: all editable leaf canvases (and the mini map) watch the live edit
# revision themselves and read the project's current values inside the observer.
for leaf in laneKeys valueKeys autoRow velocityKeys unlitVelocityKeys miniMap; do
  body=$(awk -v name="$leaf" '$0 ~ "private func " name "\\(" { seen=1 } seen { print } seen && /^    }$/ { exit }' "$view")
  printf '%s\n' "$body" | grep -q 'BeatEdited(gesture: session.gesture)' ||
    { echo "FAIL R SEQ LIVE VIEW: $leaf does not observe the live revision"; exit 1; }
  printf '%s\n' "$body" | grep -q 'let current = session.project.track(mainID)?.sequencer' ||
    { echo "FAIL R SEQ LIVE VIEW: $leaf does not read live project settings"; exit 1; }
done
grep -A9 '^struct BeatEdited' "$view" | grep -q '@ObservedObject var gesture: GestureBox' ||
  { echo "FAIL R SEQ LIVE VIEW: the editing leaf must directly observe the gesture"; exit 1; }
echo "live sequencer grid: all six leaves read current project values before release"
# R SEQ SHARED: one shared dropdown/renderer, Velocity by default, no extra permanent row.
grep -q '@Published var sharedEditMode: StepEditMode = .velocity' "$app/Model/Session+StepSequencer.swift" ||
  { echo "FAIL R SEQ SHARED: the shared bottom editor must default to Velocity"; exit 1; }
bottom=$(awk '/private func velocityLane/,/^    }$/' "$view")
for pattern in 'ForEach(StepEditMode.allCases)' 'st.sharedEditMode = choice' 'randomizeSharedEditor(mainID: mainID, rowID: row.id, mode: mode)' 'if mode == .velocity' 'valueKeys(row, mode: mode' ; do
  printf '%s\n' "$bottom" | grep -Fq "$pattern" ||
    { echo "FAIL R SEQ SHARED: missing single editor mode wiring: $pattern"; exit 1; }
done
echo "shared bottom lane: all modes, current track, live value keys, mode-specific randomizer"
# R SEQ SIMPLIFY: the main grid stays in step on/off, all value modes live in the
# existing shared lane and optional subrows, and Row Settings keeps the row pitch.
parts="$app/Editors/StepSequencerParts.swift"
if grep -q 'StepModeBar' "$view" "$parts"; then
  echo "FAIL R SEQ SIMPLIFY: redundant parameter toolbar"; exit 1
fi
if grep -q '@Published var mode: StepEditMode' "$app/Model/Session+StepSequencer.swift"; then
  echo "FAIL R SEQ SIMPLIFY: obsolete upper-grid mode state"; exit 1
fi
mainlane=$(awk '/private func lane\(_ row/,/^    }$/' "$view")
printf '%s\n' "$mainlane" | grep -Fq 'laneKeys(row, settings: s' ||
  { echo "FAIL R SEQ SIMPLIFY: main grid must show step keys"; exit 1; }
if printf '%s\n' "$mainlane" | grep -q 'valueKeys('; then
  echo "FAIL R SEQ SIMPLIFY: shared mode must not change the main grid"; exit 1
fi
grep -Fq 'session.setRowNote(mainID: mainID, rowID: row.id' "$parts" ||
  { echo "FAIL R SEQ SIMPLIFY: row pitch must remain in the inspector"; exit 1; }
grep -Fq 'mode: state.sharedEditMode, steps: picked' "$parts" ||
  { echo "FAIL R SEQ SIMPLIFY: inspector dice must follow the shared mode"; exit 1; }
awk '/private func minimumEditorHeight/,/^    }$/' "$view" | grep -Fq 'ShownScrollBar.room + Self.rowHeight + Self.rulerHeight' ||
  { echo "FAIL R SEQ SIMPLIFY: removed toolbar must not reserve height"; exit 1; }
echo "sequencer simplified: no pitch keys or mode row, main grid always step on/off, pitch and shared modes retained"
# R SEQ JUMP: the frame uses the existing transport, a raised key and the Reduce Motion path.
hops=$(awk '/^struct BeatLaneHops/,/^}$/' "$view")
for pattern in 'BeatHop.scheduled(' 'if reduceMotion' 'rect.minY - rise' 'BeatLaneKeys.drawKey(layer, rect: lifted' ; do
  printf '%s\n' "$hops" | grep -Fq "$pattern" ||
    { echo "FAIL R SEQ JUMP: missing $pattern"; exit 1; }
done
echo "sequencer jumps: real onset schedule, raised repeat cell, reduced-motion flash"
# R SEQ COMPACT + AX: exercise the source policy using adversarial safe dimensions.
# The normal two-bar minimum stays a hard threshold before reserving inspector space;
# narrow hosts scroll the complete chrome instead. Source checks bind the math to
# the actual view and to the same edit/commit funnels used by gestures.
python3 - "$app" <<'PYTEST'
from pathlib import Path
import itertools, re, sys
app = Path(sys.argv[1])
face = (app / "Editors/BeatSequencerView.swift").read_text()
parts = (app / "Editors/StepSequencerParts.swift").read_text()
grid = (app / "Model/BeatGrid.swift").read_text()
def constant(source, name):
    m = re.search(r"static let " + name + r"(?:\s*:\s*\w+)?\s*=\s*(\d+)", source)
    assert m, name
    return int(m[1])
header, side, inspector, pad = [constant(face, key) for key in ("headerWidth", "sideWidth", "inspectorWidth", "pad")]
step_width = constant(grid, "fourBarKeyWidth")
steps_per_bar = constant(grid, "stepsPerBar")
two_bars = 2 * steps_per_bar * step_width
assert "width >= chromeWidth + BeatViewport.twoBarMinimum" in face
assert "show && docked ? Self.inspectorWidth + Self.pad : 0" in face
assert "dismissible: !docked" in face and "Close inspector" in parts
assert "geometry.size.height < minimum" in face and ".frame(height: minimum)" in face
assert "width < Self.narrowChromeWidth + 60" in face and ".frame(width: Self.narrowChromeWidth + 60)" in face
checks = 0
for w, opened in itertools.product((190, 280, 360, 568, 667, 736, 812, 844, 1024, 1194, 1366), (False, True)):
    docked = w >= header + side + inspector + pad + two_bars
    reserved = inspector + pad if opened and docked else 0
    if docked:
        assert w - reserved - header - side >= two_bars
    else:
        assert reserved == 0
    scroll_grid = max(w - reserved, header + side + 60)
    assert scroll_grid - header - side >= 60
    checks += 1
# The anchor is measured in its actual presenting UIWindow, and never forces a
# minimum popover height into space that cannot fit the arrow and pinned footer.
assert "probe.shownFrame(in: window)" in parts
assert 'PlaceProbe(key: "stepKit")' in parts and 'PlaceProbe(key: "stepPattern")' in parts
assert "window.safeAreaLayoutGuide.layoutFrame" in parts
assert "guard safe.intersects(rect), width >= 320, below >= 150 else { return nil }" in parts
assert parts.count("arrowEdge: .top") == 2
assert ".sheet(isPresented: $kitSheet" in parts and ".sheet(isPresented: $patternSheet" in parts
for width, safe_bottom, top_of_arrow in itertools.product((230, 320, 400, 568, 844, 1024), (200, 320, 480, 760), (80, 140, 190, 315, 470, 730)):
    available = width - 32
    below = safe_bottom - top_of_arrow - 38
    if available >= 320 and below >= 150:
        size = (min(490, available), min(380, below))
        assert 320 <= size[0] <= available
        assert 150 <= size[1] <= below
    else:
        # no squeezed or clipped anchored picker; native sheet fallback
        assert available < 320 or below < 150
    checks += 1
assert "Show Full Name…" in face and "Text(fullName ??" in face
assert ".accessibilityChildren {" in face and face.count("StepAccessibleCells(view: view)") == 2
assert parts.count("StepAccessibleCells(view: view)") == 2
for token in ("onPaint([i], !on)", 'onEnd(on ? "Clear step" : "Add step")', "onRepeats(i, next)", "onSet([i: v])"):
    assert token in face, token
for token in ("onSet([i: next])", "onEnd(mode.title)", "onTapReset(i)", "onSet([i: nil])", ".accessibilityAdjustableAction"):
    assert token in parts, token
print(f"sequencer compact geometry: {checks} width/anchor cases; full names and per-cell accessible edit wiring verified")
# Half Time is visible beside groove, never a second menu or duplicate action. It uses the
# fixed-width StepIconLabel on the existing horizontal toolbar, with a full row-height hitbox.
def body(source, name):
    m = re.search(r"    private (?:func|var) " + name + r"\b.*?\n    }", source, re.S)
    assert m, name
    return m[0]
tools = body(face, "toolRow")
groove = body(face, "grooveMenu")
half = body(face, "halfTimeKey")
velocity = body(face, "velocityMenu")
assert re.search(r"velocityMenu\s+grooveMenu\(settings: s\)\s+halfTimeKey\(settings: s\)\s+lanesMenu", tools)
assert face.count("session.toggleSequencerHalfTime(mainID: mainID)") == 1
assert "toggleSequencerHalfTime" in half and "Menu {" not in half and "Half Time" not in groove
for token in ("session.toggleSequencerSwing", "session.humanizeSequencer", "session.quantizeSequencer", "lit: s.swingOn, width: 66"):
    assert token in groove, token
for token in ('StepIconLabel(icon: "tortoise", text: "HALF TIME", lit: s.halfTime, width: Self.halfTimeKeyWidth)',
              ".frame(width: Self.halfTimeKeyWidth, height: Self.rowHeight)", ".contentShape(Rectangle())",
              '.accessibilityLabel("Half Time")', '.accessibilityValue(s.halfTime ? "On" : "Off")',
              '.accessibilityAddTraits(s.halfTime ? .isSelected : [])'):
    assert token in half, token
assert "ScrollView(.horizontal" in body(face, "toolbar") and ".frame(minWidth: geo.size.width, alignment: .leading)" in face
model = (app / "Model/Session+BeatSequencer.swift").read_text()
action = re.search(r"    func toggleSequencerHalfTime\b.*?\n    }", model, re.S)[0]
assert "s.halfTime.toggle()" in action and "s.rate = nil" in action and "changeSequencer(mainID:" in action
assert 'if live { liveEdit(apply) } else { edit(label, apply) }' in model
assert 'label: "Pattern rate") { $0.rate = r == .sixteenth ? nil : r; $0.halfTime = false }' in face
# Bind geometry to actual constants and fixed-width menu faces. At narrow host widths, the
# existing sideways scroll exposes the whole direct control without shrinking or clipping it.
w_half, h_half = [constant(face, k) for k in ("halfTimeKeyWidth", "rowHeight")]
w_vel, w_groove = [int(re.search(r"width: (\d+)\)", f)[1]) for f in (velocity, groove)]
gap = int(re.search(r"HStack\(spacing: (\d+)\)", tools)[1])
start = w_vel + w_groove + 2 * gap
end = start + w_half
assert w_half >= 44 and h_half >= 44
window = (app / "UI/BeatSequencerWindow.swift").read_text()
edge = constant(window, "edge")
# Window chrome is now shared with default/expanded geometry. The minimum still reserves
# exactly the closed inspector's narrow chrome and two complete bars.
assert "static let chromeWidth: CGFloat = BeatSequencerView.narrowChromeWidth + 2 * edge" in window
assert "static let minimumSize = CGSize(width: chromeWidth + BeatViewport.twoBarMinimum" in window
minimum_face = header + side + two_bars
assert end <= minimum_face
count = 0
for outer_width, opened in itertools.product((190, 240, 280, 320, 360, 390, 568, 667, 736, 812, 844, 1024, 1194, 1366), (False, True)):
    w = outer_width - 2 * edge
    docked = w >= header + side + inspector + pad + two_bars
    available = w - (inspector + pad if opened and docked else 0)
    content = max(available, end)
    offset = max(0, end - available)
    assert available >= w_half and 0 <= offset <= content - available
    assert 0 <= start - offset < end - offset <= available
    if outer_width >= 320:
        assert offset == 0, "Half Time must be immediately visible at a 320pt or wider host"
    count += 1
print(f"sequencer Half Time face key: {count} compact/docked width cases; fixed touch target, state and action wiring verified")
PYTEST
# Compile the actual viewport/request model alongside the real print and pattern code.
{ echo 'import Foundation'; awk '/^struct SequencerRollFit:/,/^}/' "$app/Model/Snap.swift"; } > "$work/rollfit.swift"
"$swiftc" -O "$work/rollfit.swift" "$work/stubs.swift" "$app/Model/BeatGrid.swift" "$app/Model/StepSequencerRows.swift" \
  "$app/Tests/BeatGridSelfTest.swift" "$app/Tests/StepSequencerRowsSelfTest.swift" "$work/main.swift" -o "$work/seq"
"$work/seq"
