#!/bin/sh
# Smooth frames on Linux (no Xcode): the rules that keep scrolling, zooming and window moves at
# the screen's rate, so a change that would bring back a per-frame cost fails here first.
#   1. every file the frame pass touches parses (swiftc -parse);
#   2. R RESTING TIMELINE: the rest rules (UI/RestingTimeline.swift › RestingPace) and the
#      smoothness tally (Model/Timeline.swift › FrameTally, ScrollMotion areas);
#   3. no display-rate redraw that never rests: every TimelineView(.animation …) passes
#      `paused:` (a RestingTimeline, a MotionGate or the transport), never `paused: false`;
#   4. nothing in the app polls on a timer faster than 30 times a second;
#   5. no `.shadow` modifier on anything that scrolls (Tracks area, piano roll, mixer, Library):
#      a shadow is drawn offscreen again every frame the view moves;
#   6. the piano roll and the Tracks area's MIDI clips draw only the notes on screen, the clips
#      fill their notes in one layer (one GPU draw, Graphics/MetalCanvas.swift), and no row of
#      the keyboard builds an array per frame;
#   7. every scroll that matters reports its area and every shell move (panels, docks, windows,
#      menus) counts as a window animation (Settings › Smoothness counts them).
# Usage: tools/frame/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
pass=0; fail=0
ok() { pass=$((pass + 1)); }
bad() { fail=$((fail + 1)); echo "  FAIL $1"; }

files="UI/RestingTimeline.swift UI/DisplayClock.swift UI/SettingsAppPanes.swift UI/AxisLockedScroll.swift UI/FaceExtras.swift
       UI/ModuleFace500.swift UI/QuickSamplerFace.swift UI/TracksRegionView.swift UI/LibraryPages.swift UI/LibrarySearchView.swift
       UI/SampleFoldersView.swift UI/AUv3FolderView.swift Editors/RollNoteGrid.swift Editors/RollKeyboard.swift Editors/PianoRollView.swift
       Editors/TuneNoteEditorView.swift Stock/RedClipPanelFace.swift Stock/RedClip/RCFaceplate.swift
       Stock/RedClip/RCMeters.swift Model/Timeline.swift Model/LiveBoxes.swift UI/Motion.swift UI/RootView.swift UI/DAWMenu.swift
       UI/FloatingPluginWindows.swift UI/FloatingRackWindow.swift UI/BeatSequencerWindow.swift UI/TracksRuler.swift UI/PunchRuler.swift
       UI/EffectBrowserView.swift"

# 1. Syntax
for f in $files; do
  if "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then ok; else bad "$f does not parse"; head -20 "$work/parse.log"; fi
done

# 2. The rest rules and the tally
{ echo "import Foundation"; awk '/^enum RestingPace /,/^}/' "$app/UI/RestingTimeline.swift"; } > "$work/resting.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failed: [String] = []
func check(_ ok: Bool, _ m: String) { if !ok { failed.append(m) } }
check(!RestingPace.mayRest(now: 10.5, lastMove: 10) && RestingPace.mayRest(now: 11, lastMove: 10)
      && !RestingPace.mayRest(now: 10.9, lastMove: 10, settle: 1) && RestingPace.mayRest(now: 12, lastMove: 10, settle: 2),
      "R RESTING TIMELINE: a layer keeps redrawing for its settle time after the last movement, then rests")
check(RestingPace.wakeEvery <= 0.25 && RestingPace.wakeEvery >= 0.1,
      "R RESTING TIMELINE: a resting layer looks for movement 4 to 10 times a second (lights within a quarter second)")
check(RestingPace.settle >= 0.5 && RestingPace.settle <= 2, "R RESTING TIMELINE: meters fall and holds glide before a rest")
TimelineSelfTest.run { ok, m in if !ok { failed.append(m) } }
print("R RESTING TIMELINE / R FRAME WATCH: \(failed.isEmpty ? "pass" : "FAIL")")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
if "$swiftc" "$work/resting.swift" "$app/Model/Timeline.swift" "$app/Model/TwoFingerSession.swift" "$app/Model/EdgeScroll.swift" "$app/Tests/TimelineSelfTest.swift" "$work/main.swift" -o "$work/rest" > "$work/build.log" 2>&1; then
  if "$work/rest"; then ok; else bad "R RESTING TIMELINE / R FRAME WATCH"; fi
else bad "rest rules do not build"; head -20 "$work/build.log"; fi

cd "$app"
# 3. Display-rate redraws rest
never=$(grep -rn "TimelineView(.animation" --include=*.swift . | grep -v "paused:" | grep -v "^./UI/RestingTimeline.swift" || true)
[ -z "$never" ] && ok || { bad "a TimelineView(.animation) that never pauses (use RestingTimeline):"; echo "$never"; }
forced=$(grep -rn "TimelineView(.*paused: false" --include=*.swift . || true)
[ -z "$forced" ] && ok || { bad "paused: false (a redraw that never rests):"; echo "$forced"; }

# 4. No timer faster than 30 a second
fast=$(grep -rnE "Timer\.(publish|scheduledTimer)\((every|withTimeInterval): *(1(\.0)? */ *([4-9][0-9]|[1-9][0-9][0-9])(\.0)?|0\.0[0-2][0-9]*)[,)]" --include=*.swift . || true)
[ -z "$fast" ] && ok || { bad "a timer faster than 30 Hz:"; echo "$fast"; }

# 5. No shadows on scrolling content
shadows=$(grep -ln "\.shadow(" UI/Tracks*.swift Editors/RollNoteGrid.swift Editors/RollKeyboard.swift Editors/PianoRollView.swift \
          UI/MixerView.swift UI/AltMixer.swift UI/Mixer*.swift UI/MeterLeaves.swift UI/LibraryPages.swift UI/LibrarySearchView.swift 2>/dev/null || true)
[ -z "$shadows" ] && ok || { bad "a .shadow on scrolling content:"; echo "$shadows"; }

# 6. Notes on screen only, one layer per clip, no arrays per row
has() { n=$(grep -c -- "$2" "$1" || true); [ "$n" -ge "$3" ] && ok || bad "$4 ($1)"; }
has Editors/RollNoteGrid.swift "guard r.maxX >= 0, r.minX <= sz.width, r.maxY >= rulerHeight, r.minY <= sz.height else { continue }" 1 "the piano roll skips notes off screen"
has UI/TracksRegionView.swift "shapes.rects.append(rect)" 1 "a MIDI clip adds its notes to one layer"
has UI/TracksRegionView.swift "list.add(shapes)" 1 "and draws it once"
rows=$(grep -rn "\[1, 3, 6, 8, 10\]\.contains" Editors UI || true)
[ -z "$rows" ] && ok || { bad "an array built per keyboard row (use RollGeometry.isBlackKey):"; echo "$rows"; }

# 7. Scrolls report their area
# The Tracks area reports every scroll and zoom step: beats, y and zoom each report through one
# viewportChanged(), which reports the area; a zoom step (set) reports once, after both values land.
has Model/LiveBoxes.swift "@Published var beats: Double = 0 { didSet { if beats != oldValue { viewportChanged() } } }" 1 "the Tracks area reports a horizontal scroll"
has Model/LiveBoxes.swift "@Published var y: Double = 0 { didSet { if y != oldValue { viewportChanged() } } }" 1 "the Tracks area reports a vertical scroll"
has Model/LiveBoxes.swift "@Published var pointsPerBeat: Double = ZoomGrid.initialPointsPerBeat { didSet { if pointsPerBeat != oldValue { viewportChanged() } } }" 1 "the Tracks area reports a zoom"
vc=$(awk '/private func viewportChanged\(\) \{/,/^    \}/' "$app/Model/LiveBoxes.swift")
echo "$vc" | grep -q "guard !batchingViewport else { return }" && echo "$vc" | grep -q "ScrollMotion.moved(.tracks)" \
  && ok || bad "viewportChanged() reports the Tracks area once it is not batching (Model/LiveBoxes.swift)"
zs=$(awk '/    func set\(_ m: BeatMap\) \{/,/^    \}/' "$app/Model/LiveBoxes.swift")
echo "$zs" | grep -q "batchingViewport = false" && [ "$(echo "$zs" | tail -2 | grep -c "viewportChanged()")" = 1 ] \
  && ok || bad "a zoom step reports once after both values land (Model/LiveBoxes.swift › ArrangeScroll.set)"
has Editors/PianoRollView.swift "ScrollMotion.moved(.pianoRoll)" 2 "the piano roll reports scroll and zoom"
has UI/AxisLockedScroll.swift "ScrollMotion.moved(.mixer)" 1 "the mixer reports its scroll"
lib=$(cat UI/LibraryPages.swift UI/LibrarySearchView.swift UI/SampleFoldersView.swift UI/AUv3FolderView.swift UI/EffectBrowserView.swift | grep -c "reportsScrollMotion(.library)" || true)
[ "$lib" -ge 11 ] && ok || bad "the Library's lists report their scroll ($lib of 11)"
has UI/DisplayClock.swift "frameWatch.tally.add(area" 1 "the display clock counts each area's frames"
has UI/Motion.swift "ScrollMotion.animated(seconds: duration(k), kind: k.rawValue)" 1 "Motion.run counts its move as a window animation"
has UI/DisplayClock.swift "let frameTime = link.targetTimestamp - link.timestamp" 1 "dropped frames are counted against the rate the screen really runs at"
has UI/Motion.swift ".onChange(of: value) { _ in ScrollMotion.animated(seconds: Motion.duration(k), kind: k.rawValue) }" 1 ".motion(_:value:) counts its move"
# The Library / Inspector swap times its two halves itself and is counted whole (slotSwapMotion).
has UI/Motion.swift "ScrollMotion.animated(seconds: Motion.slotSwapDuration" 1 "the Library / Inspector swap counts its whole length"
has UI/RootView.swift ".slotSwapMotion(value: session.leftPanel)" 1 "the Library / Inspector slot counts its swap"
old=$(grep -rn "\.animation(Motion\." --include=*.swift . | grep -v "\.animation(Motion\.slotSwapIn)\|\.animation(Motion\.slotSwapOut)" || true)
[ -z "$old" ] && ok || { bad "a shell move not counted in Smoothness (use .motion(kind, value:)):"; echo "$old"; }

echo "frame: $pass passed, $fail failed"
[ "$fail" -eq 0 ]
