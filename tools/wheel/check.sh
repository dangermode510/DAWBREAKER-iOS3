#!/bin/sh
# Mouse-wheel scrolling on Linux (no Xcode). iPadOS hands each mouse-wheel notch over as a scroll
# that begins and ends at once, often with no step in between. The custom-scrolled areas (Tracks
# area lanes and headers, piano roll, audio editor, Step Sequencer grid, Quick Sampler, PITCHLINE
# notes) used to move only on a changed step, so slow notches did nothing and a spin stopped short.
# This check feeds each area a wheel the way iPadOS does and asserts it reaches the true end:
#   Tracks area     down to the last track (TrackRows.maxScroll), back up to the first; ⌘-wheel
#                   sideways through the song; a 1 pt notch still moves.
#   shrunk headers  each notch moves the focus one track, all the way to the last.
#   piano roll      down to the lowest note row and up to the highest (RollGeometry.clampedScrollRows).
#   audio editor    the wheel (up / down only) scrolls it through time.
#   mixer           a pointer scroll is never held back while its axis is undecided (ScrollAxisLock).
#   trackpad        unchanged: resting fingers under the dead zone still move nothing.
# Source rules: both gesture files take wheel notches on their own recognizer and move in the
# began / changed / ended states.
# Usage: tools/wheel/check.sh [path/to/swiftc]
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
  awk '/^struct TrackRows/,/^}/' "$app/Model/TrackFocus.swift"
  awk '/^struct HeaderFocusScroll/,/^}/' "$app/Model/TrackFocus.swift"
  echo "enum RollGeometry {"
  awk '/static func clampedScrollRows/,/^    }/' "$app/Editors/RollKeyboard.swift"
  echo "}"
  echo "enum BeatMap {"
  awk '/static func scrollAfterPan/,/^    }/' "$app/Model/Timeline.swift"
  echo "}"
  cat <<'SWIFT'
enum Trackpad { static func scrollDelta(_ d: CGPoint, command: Bool) -> CGPoint { command ? CGPoint(x: d.y, y: d.x) : d } }
var bad = 0, good = 0
func expect(_ ok: Bool, _ m: String) { if ok { good += 1 } else { bad += 1; print("  FAIL " + m) } }

/// One notch the way iPadOS sends it: began (maybe with its travel), maybe one changed, ended.
/// `shape` 0: began + ended only, travel on ended; 1: travel already on began; 2: began, changed, ended.
/// Returns the content moves, as the recognizers apply them (began/changed: step, ended: end).
func notch(_ lock: inout TrackpadScrollLock, dy: CGFloat, shape: Int, command: Bool = false) -> [CGPoint] {
    lock.begin(wheel: true)
    let t = CGPoint(x: 0, y: dy)
    var out: [CGPoint] = []
    switch shape {
    case 0: out.append(lock.step(translation: .zero, command: command)); out.append(lock.end(translation: t, command: command))
    case 1: out.append(lock.step(translation: t, command: command)); out.append(lock.end(translation: t, command: command))
    default:
        out.append(lock.step(translation: .zero, command: command))
        out.append(lock.step(translation: CGPoint(x: 0, y: dy / 2), velocity: .zero, command: command))
        out.append(lock.end(translation: t, command: command))
    }
    return out.filter { $0 != .zero }
}

var lock = TrackpadScrollLock()
for shape in 0...2 {
    let moves = notch(&lock, dy: 7, shape: shape)
    let sum = moves.reduce(0) { $0 + $1.y }
    expect(sum == 7, "a 7 pt wheel notch (shape \(shape)) moves the content 7 pt (moved \(sum))")
}
expect(notch(&lock, dy: 1, shape: 0).reduce(0) { $0 + $1.y } == 1, "a 1 pt wheel notch still moves (under the trackpad's dead zone)")

// Tracks area: 60 tracks of 106 pt (lane + gap), 600 pt of rows on screen.
var rows = TrackRows(heights: Array(repeating: 106, count: 60), view: 600)
var y = 0.0
var n = 0
while n < 5000 {
    for d in notch(&lock, dy: -12, shape: n % 3) { y = rows.clamped(y - Double(d.y)) }   // wheel down: content up
    n += 1
    if y >= rows.maxScroll { break }
}
expect(y == rows.maxScroll, "Tracks area: the wheel reaches the last track (y \(y) of \(rows.maxScroll))")
expect(rows.shown(at: y).contains(59), "Tracks area: the last track is on screen at the end")
for k in 0..<2000 { for d in notch(&lock, dy: 12, shape: k % 3) { y = rows.clamped(y - Double(d.y)) } }
expect(y == 0, "Tracks area: the wheel comes all the way back to the first track (y \(y))")

// ⌘-wheel: sideways through the song (the Tracks area's pan: scrollAfterPan).
var beats = 0.0
let ppb = 40.0
for k in 0..<400 { for d in notch(&lock, dy: -10, shape: k % 3, command: true) { beats = BeatMap.scrollAfterPan(start: beats, by: Double(d.x) / ppb) } }
expect(beats == 100, "Tracks area: ⌘-wheel scrolls sideways the whole way (\(beats) beats of 100)")

// Shrunk headers: every notch steps one track until the last.
var focus = 0
var hs = HeaderFocusScroll()
for k in 0..<80 {
    hs.reset(wheel: true)
    for d in notch(&lock, dy: -3, shape: k % 3) { focus = min(59, max(0, focus + hs.moved(Double(d.y)))) }
}
expect(focus == 59, "shrunk headers: the wheel steps the focus to the last track (at \(focus))")

// Piano roll: scrollRows from the top note down to the lowest and back.
let visible = 24.0, rowH = 14.0
var top = 127.0
for k in 0..<3000 { for d in notch(&lock, dy: -10, shape: k % 3) { top = RollGeometry.clampedScrollRows(top + Double(d.y) / rowH, visibleRows: visible) } }
expect(top == visible - 1, "piano roll: the wheel reaches the lowest note row (top row \(top))")
for k in 0..<3000 { for d in notch(&lock, dy: 10, shape: k % 3) { top = RollGeometry.clampedScrollRows(top + Double(d.y) / rowH, visibleRows: visible) } }
expect(top == 127, "piano roll: the wheel reaches the highest note row (top row \(top))")

// Audio editor: only sideways; the wheel scrolls time (RollGestures.wheelScrollsSideways = ⌘ swap).
var aeBeats = 0.0
for k in 0..<100 { for d in notch(&lock, dy: -10, shape: k % 3, command: true) { aeBeats = max(0, aeBeats - Double(d.x) / ppb) } }
expect(aeBeats == 25, "audio editor: the wheel scrolls it through time (\(aeBeats) beats of 25)")

// Mixer (UIScrollView + ScrollAxisLock): a short pointer notch decides at once and is never put back.
let a = ScrollAxisLock.axis(for: CGPoint(x: 0, y: 1.5), pointer: true)
expect(a == .vertical, "mixer: a 1.5 pt wheel notch decides the axis at once")
let o = ScrollAxisLock.locked(CGPoint(x: 0, y: 300), start: CGPoint(x: 0, y: 290), axis: nil, pointer: true)
expect(o == CGPoint(x: 0, y: 300), "mixer: an undecided pointer scroll is never pulled back to where it began")
expect(ScrollAxisLock.locked(CGPoint(x: 0, y: 300), start: CGPoint(x: 0, y: 290), axis: nil) == CGPoint(x: 0, y: 290),
       "mixer: a finger on the glass still waits for its axis")
expect(ScrollAxisLock.axis(for: CGPoint(x: 0, y: 1.5)) == nil, "mixer: a finger's short start still waits")

// Trackpad behaviour unchanged.
var tp = TrackpadScrollLock()
tp.begin()
expect(tp.step(translation: CGPoint(x: 0.5, y: 0.5), velocity: CGPoint(x: 3, y: 3), command: false) == .zero
       && tp.end(translation: CGPoint(x: 0.6, y: 0.6), command: false) == .zero,
       "trackpad: resting fingers under the dead zone still move nothing, even when the scroll ends")
tp.begin()
let s1 = tp.step(translation: CGPoint(x: 0.1, y: 0.8), velocity: CGPoint(x: 20, y: 320), command: false)
let s2 = tp.end(translation: CGPoint(x: 0.2, y: 3.0), command: false)
expect(s1.y + s2.y == 3.0, "trackpad: travel that arrives with the ended event still moves (\(s1.y + s2.y))")

print("wheel model: \(good) passed, \(bad) failed")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/wheel.swift"
"$swiftc" "$work/wheel.swift" -o "$work/wheel" 2>&1 | grep -v "^$" || true
[ -x "$work/wheel" ] && "$work/wheel" || fail=1

rule() { if ! eval "$1"; then echo "  FAIL $2"; fail=1; fi; }
for f in UI/TracksGestures.swift Editors/TwoFingerGestures.swift; do
  rule 'grep -q "Trackpad.scrollRecognizers(target: co" "$app/$f"' "$f: scrolls come from Trackpad.scrollRecognizers (a wheel recognizer of its own)"
  rule 'grep -q "scrollLock.begin(wheel: wheel)" "$app/$f"' "$f: the scroll lock knows a wheel notch"
  rule 'grep -q "scrollLock.end(translation:" "$app/$f"' "$f: the ended state moves what the scroll travelled"
  rule '! grep -q "guard g.state == .changed else" "$app/$f"' "$f: a scroll must not move only on changed steps (wheel notches have none)"
  rule '! grep -q "allowedScrollTypesMask = .all" "$app/$f"' "$f: one scroll recognizer for everything can't tell a wheel"
done
rule 'grep -q "wheelScrollsSideways: true" "$app/Editors/AudioEditorView.swift"' "the audio editor scrolls through time with the wheel"
rule 'grep -q "pointer: pointer" "$app/UI/AxisLockedScroll.swift"' "the mixer's axis lock never holds a pointer scroll back"
[ $fail = 0 ] && echo "wheel: pass" || { echo "wheel: FAIL"; exit 1; }
