#!/bin/sh
# Two-finger trackpad scroll on Linux (no Xcode). The Tracks area's and the editors' trackpad
# scroll (UI/Trackpad.swift › TrackpadScrollLock) must move the content on the very first event:
# a trackpad's first steps are under a point, so the first step's speed decides the axis (no
# dead zone the content waits in). Then the source rules that keep a trackpad scroll light in the
# piano roll: its scroll and zoom live in boxes only the keyboard, grid, scroll bar, velocity lane
# and Snap readout watch (the header and the rest never redraw on a scroll or pinch step), the
# audio editor's the same (AEViewBox), and a pointer move never
# redraws the piano roll, the audio editor or the Q-Sampler (PointerSpot, not view state).
# Usage: tools/trackpad/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

{
  echo "import Foundation"
  awk '/^enum TwoFingerIntent/,/^}/' "$app/Model/TwoFingerSession.swift"
  awk '/^enum ScrollAxisLock/,/^}/' "$app/UI/AxisLockedScroll.swift" | awk '/static func inverted/{skip=1} skip&&/^    }/{skip=0;next} !skip'
  awk '/^struct TrackpadScrollLock/,/^}/' "$app/UI/Trackpad.swift"
  cat <<'SWIFT'
enum Trackpad { static func scrollDelta(_ d: CGPoint, command: Bool) -> CGPoint { command ? CGPoint(x: d.y, y: d.x) : d } }
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL " + m) } }
var lock = TrackpadScrollLock()
lock.begin()
// A real trackpad start: sub-point steps at a few hundred points per second.
let a = lock.step(translation: CGPoint(x: 0.1, y: 0.8), velocity: CGPoint(x: 20, y: 320), command: false)
let b = lock.step(translation: CGPoint(x: 0.3, y: 2.0), velocity: CGPoint(x: 40, y: 360), command: false)
expect(a == CGPoint(x: 0, y: 0.8), "the first trackpad step must move the content (got \(a))")
expect(b == CGPoint(x: 0, y: 1.2), "later steps move by their own step on the locked axis (got \(b))")
lock.begin()
let side = lock.step(translation: CGPoint(x: 0.9, y: 0.2), velocity: CGPoint(x: 500, y: 60), command: false)
expect(side == CGPoint(x: 0.9, y: 0), "a sideways start scrolls sideways at once (got \(side))")
lock.begin()
let still = lock.step(translation: CGPoint(x: 0.5, y: 0.5), velocity: CGPoint(x: 3, y: 3), command: false)
expect(still == .zero, "fingers resting (no speed, under the dead zone) move nothing")
let far = lock.step(translation: CGPoint(x: 1, y: 6), velocity: .zero, command: false)
expect(far == CGPoint(x: 0, y: 6), "travel past the dead zone decides by travel and moves the whole way (got \(far))")
lock.begin()
let swapped = lock.step(translation: CGPoint(x: 0, y: 1), velocity: CGPoint(x: 0, y: 300), command: true)
expect(swapped == CGPoint(x: 1, y: 0), "⌘ swaps the axes from the first step (got \(swapped))")
print("trackpad first step: \(bad == 0 ? "pass" : "FAIL")")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/lock.swift"
"$swiftc" "$work/lock.swift" -o "$work/lock" && "$work/lock" || fail=1

rule() { if ! eval "$1"; then echo "  FAIL $2"; fail=1; fi; }
roll="$app/Editors/PianoRollView.swift"
rule '! grep -q "@State private var scrollBeats\|@State private var scrollRows" "$roll"' "the piano roll's scroll must not be view state (every step redrew the header and all)"
rule 'grep -q "@State private var scroll = RollScroll()" "$roll"' "the piano roll keeps its scroll in RollScroll"
n=$(grep -c "RollWatching(scroll: scroll, zoom: session.rollZoom)" "$roll" || true)
rule '[ "$n" -ge 3 ]' "the keyboard, the grid and the velocity lane each watch the scroll and zoom ($n found)"
# Zoom: a pinch in the piano roll must not publish the session (every view in the app redrew).
rule '! grep -q "@Published var editorPointsPerBeat\|@Published var editorRowHeight" "$app/Model/Session.swift"' "the piano roll's zoom must not be a published session property"
rule 'grep -q "let rollZoom = RollZoom()" "$app/Model/Session.swift"' "the session keeps the roll's zoom in RollZoom"
rule '! grep -q "session.editorPointsPerBeat\|session.editorRowHeight" "$app/Editors/RollNoteGrid.swift" "$app/Editors/VelocityLane.swift"' "the grid and velocity lane get the zoom handed in (else a pinch skips them)"
n=$(grep -c "Watching(session.rollZoom)" "$roll" || true)
rule '[ "$n" -ge 1 ]' "the roll header's Snap menu watches the zoom (Line / Cell readout) ($n found)"
# Audio editor: scroll and zoom live in AEViewBox; the model never publishes them.
ae="$app/Editors/AudioEditorView.swift"
n=$(awk '/^final class AudioEditorModel/,/^}/' "$app/Model/AudioEditing.swift" | grep -c "@Published var pointsPerBeat\|@Published var scrollBeats" || true)
rule '[ "$n" = 0 ]' "the audio editor's scroll / zoom must not publish the whole editor model"
rule 'grep -q "let view = AEViewBox()" "$app/Model/AudioEditing.swift"' "the audio editor keeps scroll / zoom in AEViewBox"
n=$(grep -c "@ObservedObject var view: AEViewBox" "$ae" || true)
rule '[ "$n" -ge 5 ]' "ruler, lane, grid, playhead and automation watch AEViewBox ($n found)"
rule '! grep -q "startBeat: model.scrollBeats" "$ae"' "the automation lane reads the scroll through AEAutomation, not the editor body"
rule 'grep -q "^final class RollScroll: ObservableObject" "$roll"' "RollScroll is the piano roll's scroll box"
for f in Editors/PianoRollView.swift Editors/AudioEditorView.swift UI/QuickSamplerFace.swift; do
  rule '! grep -q "@State private var pointer: CGPoint" "$app/$f"' "$f: the pointer must not be view state (each pointer move redrew the editor)"
  rule 'grep -q "onContinuousHover { pointer.follow(\$0) }" "$app/$f"' "$f: the pointer is kept in a PointerSpot"
done
for f in UI/TracksGestures.swift Editors/TwoFingerGestures.swift; do
  rule 'grep -q "scrollLock.step(translation: [a-z]*, velocity: g.velocity(in:" "$app/$f"' "$f: the trackpad scroll passes its speed so the first step moves"
done
# Knobs, sliders and faders: a two-finger trackpad scroll (nothing pressed) passes over them. It
# must never grab one (a knob's grab switched the mixer's scroll off: the "frozen" mixer), and once
# every touch is up no knob may still hold the scroll off.
rule 'grep -q "static func grabMayStart(started: Bool, pressed: Bool = PressDown.isDown) -> Bool { started || pressed }" "$app/UI/ToolCursor.swift"' "PressDown.grabMayStart: a new grab needs a press"
rule 'grep -q "KnobTurnActivity.releaseAll()" "$app/UI/ToolCursor.swift"' "every touch-up and interruption releases knob scroll holds"
rule 'grep -q "TrackReorderHold.end()" "$app/UI/ToolCursor.swift"' "every touch-up and interruption releases track reorder holds"
rule 'grep -q "clearForInterruption()" "$app/UI/ToolCursor.swift"' "PressDownTracker reset must restore input after interruption"
n=$(grep -c "guard PressDown.grabMayStart(started:" "$app/UI/KnobTurn.swift" || true)
rule '[ "$n" = 2 ]' "the knob drag and the slider drag check for a press ($n found)"
rule 'grep -q "updating(\$down) { _, state, _ in state = PressDown.isDown }" "$app/UI/KnobTurn.swift"' "a slider holds the scroll only while pressed"
for f in UI/Hardware.swift:2 UI/AltShell.swift:1 UI/FaderDock.swift:2; do
  file=${f%%:*}; want=${f##*:}
  n=$(grep -c "guard PressDown.grabMayStart(started:" "$app/$file" || true)
  rule '[ "$n" = "$want" ]' "$file: every fader and stereo pan drag checks for a press ($n of $want)"
done
for f in UI/Hardware.swift UI/AltShell.swift UI/FaderDock.swift; do
  n=$(grep -c "DragGesture(minimumDistance: 1)" "$app/$f" || true)
  m=$(grep -c "guard PressDown.grabMayStart(started:" "$app/$f" || true)
  rule '[ "$n" -le "$m" ]' "$f: a fader drag without the press check ($n drags, $m checks)"
done
# Every other drag in the app (step keys, keyboards, pads, sliders on faces, window edges, the
# playhead, rulers, lanes): a two-finger trackpad scroll passing over must never be taken. Each
# DragGesture goes through PressDown (PressGate, grabMayStart, dragIsEdit / clipDragMayStart or a
# PressDown read), follows a LongPressGesture (`sequenced(before:`, a hold needs a press), or says
# on its line which rule it reads (`// press: …`). A new drag that skips all of them fails here.
{
  echo "import Foundation"
  echo "enum PressDown { static var isDown = false; static var pressedLately = false }"
  awk '/^final class PressGate/,/^}/' "$app/UI/ToolCursor.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL " + m) } }
let a = CGPoint(x: 10, y: 10), b = CGPoint(x: 40, y: 12)
let gate = PressGate()
expect(!gate.admit(a, pressed: false) && !gate.admit(a, pressed: false) && !gate.end(a, pressedLately: false),
       "a trackpad scroll (nothing pressed) is never taken, to its end")
expect(!gate.admit(b, pressed: false) && gate.admit(b, pressed: true) && gate.admit(b, pressed: false) && gate.end(b, pressedLately: false),
       "a real press the tracker saw a step late is taken from then on, to its end")
expect(gate.end(a, pressedLately: true), "a tap the tracker saw only as it lifted still counts")
expect(gate.admit(a, pressed: true) && !gate.admit(b, pressed: false), "a drag from a new start is a new drag")
expect(gate.admit(a, pressed: true), "real drag accepted before cancellation")
gate.reset()
expect(!gate.admit(a, pressed: false) && !gate.end(a, pressedLately: false),
       "cancellation rejects a later unpressed scroll from exactly the same start")
expect(gate.admit(a, pressed: true) && gate.end(a, pressedLately: false),
       "the next actual click or touch at that location still works")
print("press gate: \(bad == 0 ? "pass" : "FAIL")")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/gate.swift"
"$swiftc" "$work/gate.swift" -o "$work/gate" && "$work/gate" || fail=1
ungated=$(cd "$app" && grep -rn "DragGesture(" --include=*.swift . | grep -v "^./Tests/" | while IFS=: read -r f l rest; do
  case "$rest" in *"sequenced(before: DragGesture"*|*"// press: "*) continue;; esac
  sed -n "$l,$((l + 14))p" "$f" | grep -q "[[:alnum:]_]*[Gg]ate\.admit(\|PressDown\.grabMayStart(\|PressDown\.dragIsEdit(\|PressDown\.clipDragMayStart(\|PressDown\.isDown" || echo "$f:$l"
done)
rule '[ -z "$ungated" ]' "a drag that a two-finger trackpad scroll can grab (no PressDown / PressGate check):
$ungated"
# The newly audited seven controls use the real PressGate in their own drag entry
# points, including cancellation. These checks complement the broad source scanner:
# an unused guard elsewhere in the view cannot satisfy the rule.
if python3 - "$app" <<'PYTHON'
import pathlib, re, sys
app = pathlib.Path(sys.argv[1])
checks = {
    'UI/NitrousSurface.swift': [('gate', 'performance.inversion = min')],
    'UI/PrismInstancesPage.swift': [('sketchGate', 'points.append')],
    'UI/PlaySurfaceView.swift': [('rangeGate', 'session.playSurfaceTypingOctave = max(-1, min(7, target))'),
                                 ('chordGate', 'press(chord, customRow:'),
                                 ('wheelGate', 'changed(min(1, max(0, 1 - Double')],
    'UI/TracksRuler.swift': [('rulerGate', 'scrub(g, x0: x0, x1: x1)'), ('rulerGate', 'step(g)')]
}
for file, marks in checks.items():
    source = (app / file).read_text()
    for gate, mutation in marks:
        # Locate a nearby admission immediately before the command, not a drag on another view.
        candidates = [m.start() for m in re.finditer(re.escape(mutation), source)]
        assert any(f'guard {gate}.admit(' in source[max(0,i-1200):i] for i in candidates), (file, mutation)
        assert f'{gate}.end(' in source and f'{gate}.reset()' in source, (file, gate, 'end + cancellation')
ruler = (app / 'UI/TracksRuler.swift').read_text()
assert ruler.count('guard rulerGate.end(g.startLocation), press != nil') == 2
assert 'p.track(distance: distance, pressed:' in ruler and 'session.restoreLoop(transport)' in ruler
play = (app / 'UI/PlaySurfaceView.swift').read_text()
assert 'guard active else { return }' in play.split('private struct PlaySurfaceExpressionWheel',1)[1]
print('7 audited drag entry points, end and cancellation checks: pass')
PYTHON
then :; else fail=1; fi
# The Step Sequencer: a sideways scroll redraws the keys, the ruler and the velocity bars only
# (BeatScroll, watched by BeatScrolled leaves), never the toolbar, the lane pads or the window.
# The leaves: ruler, a lane's On/Off keys, a lane's or subrow's value keys, an automation row's
# keys, the velocity bars, the velocity lane's unlit-steps keys and the strip's mini map (its
# outline of the steps on screen); each in its own function.
seq="$app/Editors/BeatSequencerView.swift"
rule 'grep -q "@State private var scroll = BeatScroll()" "$seq"' "the sequencer keeps its scroll in BeatScroll, held in @State (never watched by the sequencer)"
rule '! grep -q "@State private var scrollX\|@State private var twoFingers\|@StateObject private var scroll" "$seq"' "the sequencer's scroll / two fingers must not be view state (every step redrew the whole sequencer)"
n=$(grep -c "BeatScrolled(scroll: scroll, available: available)" "$seq" || true)
leaves=$(awk '/    private func [a-zA-Z]*\(/ { f = $3; sub(/\(.*/, "", f) } /BeatScrolled\(scroll: scroll, available: available\)/ { print f }' "$seq" | sort | tr '\n' ' ')
rule '[ "$n" = 7 ] && [ "$leaves" = "autoRow grid laneKeys miniMap unlitVelocityKeys valueKeys velocityKeys " ]' "the ruler, the lanes' keys (On/Off, values, automation), the velocity bars and the mini map watch the scroll, nothing else ($n found in: $leaves)"
rule 'grep -q "scroll.scroll(by: dx, available: available)" "$seq"' "the sequencer's two-finger / trackpad scroll moves BeatScroll"
rule 'grep -q "ScrollMotion.moved(.sequencer)" "$seq" && grep -q "reportsScrollMotion(.sequencer)" "$seq"' "the sequencer's scrolls count in Smoothness (R SEQ STALL)"
rule 'grep -q "R SEQ STALL" "$app/Tests/BeatSequencerSelfTest.swift"' "the live Step Sequencer stall line (R SEQ STALL)"
rule 'grep -q "@State private var toolbarBar = ScrollSpanBox()" "$seq" && grep -q "feedsScrollBars(x: toolbarBar, y: nil)" "$seq" && grep -q "ShownScrollBar(box: toolbarBar, axis: .horizontal)" "$seq"' "the sequencer toolbar scrolls sideways with an always-shown bar, its box in @State (only the bar redraws)"
rule '! grep -q "ViewThatFits" "$seq"' "the sequencer toolbar is always one scroll view (its bar always shows)"
[ $fail = 0 ] && echo "trackpad: pass" || { echo "trackpad: FAIL"; exit 1; }
