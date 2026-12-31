#!/bin/sh
# The mixer on Linux (no Xcode): the strip-as-values rules in Model/MixerModel.swift via
# Tests/MixerSelfTest.swift (a strip redraws only when its own state changed, the layout, the
# strips on screen), then times what the mixer does on every session change for a 200-track
# project (build the layout, count the strips to redraw) as percent of one core at 60 Hz, and
# checks the source rules that keep the mixer fast: strips never watch the session, no shadows
# or per-strip geometry readers, the clip tile draws peaks not samples. Then flings a 108-strip
# mixer end to end in both themes (R MIXER SCROLL): how many strips change per frame (only the
# ones at the screen's edges, never a redraw of the rest), none built mid-scroll once warm, and
# the scroll path's own time per frame.
# Usage: tools/mixer/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
fail=0

# Source rules.
# MIXER CHROME: the actual dock owns the window title, grip, maximize and close;
# neither toolbar repeats that title. Keep both narrow and wide functional controls.
if ! grep -Fq 'dockBar(title: "MIXER", dock: .mixer, close: { session.mixerPaneOpen = false }, grabber: true' "$app/UI/RootView.swift"; then
  echo "  FAIL the mixer must keep its titled, resizable, closable dock"; fail=1
fi
if awk '/^struct AltMixerView:/,/^private struct AltStrip:/' "$app/UI/AltMixer.swift" | grep -nE 'AltWindowTitle|Text\("(Mixer|MIXER)"\)'; then
  echo "  FAIL the mixer's controls repeat its dock title"; fail=1
fi
if ! awk '/^    private func compactHeader\(/,/^    private var previewMenu/' "$app/UI/AltMixer.swift" | grep -Fq 'addTrackMenu(compact: true)'; then
  echo "  FAIL the narrow mixer lost its pinned Add action"; fail=1
fi
if ! awk '/^    private var header: some View/,/^    }/' "$app/UI/AltMixer.swift" | grep -Fq 'AltSegmented(options: ["Tracks", "Returns"]'; then
  echo "  FAIL the wide mixer lost its Tracks/Returns selector"; fail=1
fi
if ! awk '/^    private var header: some View/,/^    }/' "$app/UI/AltMixer.swift" | grep -Fq 'addTrackMenu()'; then
  echo "  FAIL the wide mixer lost its Add Track action"; fail=1
fi
for page in Tracks Returns VCAs Master; do
  if ! awk '/^    private func compactHeader\(/,/^    private var previewMenu/' "$app/UI/AltMixer.swift" | grep -Fq "Label(\"$page\""; then
    echo "  FAIL the narrow mixer lost its $page page"; fail=1
  fi
done
for fn in 'HelpButton(window: "Mixer")' 'MixGroupsKey()' 'MixSnapshotsMenu()' 'previewMenu'; do
  for section in compactHeader header; do
    if ! awk -v section="$section" '
      /^    private (func|var) / { if (seen) exit; if (index($0, section) != 0) seen = 1 }
      seen { print }
    ' "$app/UI/AltMixer.swift" | grep -Fq "$fn"; then
      echo "  FAIL $section lost $fn"; fail=1
    fi
  done
done
for f in MixerPluginSlots MixerStripParts MixerFolderRail MonitorKey MixerClipDrag; do
  if grep -n "@EnvironmentObject.*Session$\|@EnvironmentObject.*: Session\b" "$app/UI/$f.swift"; then
    echo "  FAIL UI/$f.swift: a mixer strip part watches the whole session (use @SessionRef)"; fail=1
  fi
done
n=$(grep -c "@EnvironmentObject var session: Session" "$app/UI/AltMixer.swift" || true)
if [ "$n" != "1" ]; then echo "  FAIL UI/AltMixer.swift: only AltMixerView may watch the session (found $n)"; fail=1; fi
for f in AltMixer MixerPluginSlots MixerStripParts MixerFolderRail MonitorKey MixerView; do
  if grep -n "\.shadow(" "$app/UI/$f.swift"; then echo "  FAIL UI/$f.swift: view shadows redraw off-screen every frame"; fail=1; fi
done
if awk '/^struct ClipTile/,/^}/' "$app/UI/MixerStripParts.swift" | grep -n "\.samples\|channelData\|\.left\[\|\.right\["; then
  echo "  FAIL ClipTile reads raw samples (draw the clip's WavePeaks span)"; fail=1
fi
if ! grep -q "\.equatable()" "$app/UI/AltMixer.swift"; then
  echo "  FAIL the mixer must draw its strips with .equatable()"; fail=1
fi
# A scroll never redraws a strip: the row never watches what is on screen, the box never
# publishes, each strip's meters go through a MeterGate (its own cell's flag), and strips get the
# live meter (swapping a strip's meter rebuilt the whole strip each time it came into view).
if awk '/^final class MixerViewportBox/,/^}/' "$app/UI/MixerStripParts.swift" | grep -n "@Published"; then
  echo "  FAIL MixerViewportBox publishes (a scroll would redraw every strip)"; fail=1
fi
if grep -n "@ObservedObject.*MixerViewportBox\|viewport\.shows\|ChannelMeter\.resting" "$app/UI/MixerStripParts.swift"; then
  echo "  FAIL a strip watches the viewport or gets a swapped meter (use MixerStripCell / MeterGate)"; fail=1
fi
grep -q "strip(s, clock.meter(s.id))" "$app/UI/MixerStripParts.swift" || { echo "  FAIL strips must get their live meter (MeterGate rests it off screen)"; fail=1; }
for spec in "AltMixer:1"; do
  f=${spec%%:*}; want=${spec##*:}
  n=$(grep -c "MeterGate(meter)" "$app/UI/$f.swift" || true)
  [ "$n" -ge "$want" ] || { echo "  FAIL UI/$f.swift: strip meter leaves must sit in a MeterGate ($n of $want)"; fail=1; }
done
if awk '/^struct DropDown/,/^}/' "$app/UI/Motion.swift" | grep -n "FolderDropClip\|clipShape"; then
  echo "  FAIL DropDown clips with a shape (a mask per strip, composited again every scroll frame): use .clipped()"; fail=1
fi

{
  echo "import Foundation"
  awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  awk '/^enum TrackKind/,/^}/' "$app/Model/Project.swift"
  awk '/^enum MonitorMode/,/^}/' "$app/Model/Project.swift"
  awk '/^enum TrackStackKind/,/^}/' "$app/Model/TrackStacks.swift"
  awk '/^enum AutomationMode/,/^}/' "$app/Model/Automation.swift"
  awk '/^enum SendMode:/,/^}/' "$app/Model/SendModes.swift"
  awk '/^enum InputMonitoring/,/^}/' "$app/Model/InputMonitoring.swift"
  # Only its cases matter here (its route rules need the audio session).
  echo "enum MonitorHold: Equatable { case speaker, feedback }"
  awk '/^struct MixerFolderRow/,/^}/' "$app/Model/MixerFolders.swift"
  awk '/^struct MixerFolderBand/,/^}/' "$app/Model/MixerFolders.swift"
  awk '/^enum MixerFolders/,/^}/' "$app/Model/MixerFolders.swift"
} > "$work/types.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
MixerSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("mixer: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }

// CPU: 200 tracks with plug-ins, 8 returns, 20 folders: on every session change the mixer builds
// its layout and SwiftUI compares each strip with the last (the count to redraw), 600 times
// (10 s of changes at 60 Hz, far more than a real session makes).
var strips: [MixerStripState] = []
var rows: [MixerFolderRow] = []
for f in 0..<20 {
    let main = MixerSelfTest.strip("SUB \(f)", kind: .bus, stack: f % 2 == 0 ? .folder : .summing)
    strips.append(main)
    rows.append(MixerFolderRow(id: main.id, parent: nil, isMain: true, collapsed: false))
    for i in 0..<9 {
        let s = MixerSelfTest.strip("T\(f)-\(i)", kind: i % 2 == 0 ? .audio : .midi, audioFX: i % 4, midiFX: i % 3, sends: [0, 1])
        strips.append(s)
        rows.append(MixerFolderRow(id: s.id, parent: main.id, isMain: false, collapsed: false))
    }
}
for _ in 0..<20 {
    let s = MixerSelfTest.strip("A", audioFX: 2, sends: [0, 1])
    strips.append(s)
    rows.append(MixerFolderRow(id: s.id, parent: nil, isMain: false, collapsed: false))
}
for _ in 0..<8 { strips.append(MixerSelfTest.strip("BUS", kind: .bus, audioFX: 1, sends: [0, 1])) }
var last = MixerModel.layout(strips: strips, folderRows: rows).strips
var sink = 0
let start = DispatchTime.now().uptimeNanoseconds
for frame in 0..<600 {
    var next = strips
    next[frame % next.count].selected = true
    let l = MixerModel.layout(strips: next, folderRows: rows)
    sink &+= MixerModel.redrawn(from: last, to: l.strips) + l.depth + l.trackCount
    last = l.strips
}
let seconds = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e9
let pct = seconds / 10 * 100
print(String(format: "mixer CPU: %d strips, layout + redraw count on every change at 60 Hz: %.3f %% of one core (sink %d)", strips.count, pct, sink))
if pct > 2 { print("  FAIL over 2 % of a core"); failed.append("cpu") }

// Scroll: 100 tracks + 8 returns (strip pitch 164 pt, 1,000 pt on screen), flung end to end and back at 3,000 and 12,000 pt/s, one report per 120 Hz
// frame. Counted per frame: strips whose own boxes change (meters live / resting, built) and
// strips built mid-scroll; timed: the scroll path's own work (MixerScrollPlan) per frame.
func fling(_ name: String, pitch: Double, screen: Double, speed: Double, warm: Bool) -> (maxTouched: Int, builds: Int, frames: Int, usPerFrame: Double) {
    let count = 108
    var plan = MixerScrollPlan()
    let first = MixerWarm.firstBuilt(viewportWidth: screen, stripWidth: pitch, count: count)
    _ = plan.configure(built: (0..<count).map { $0 < first }, lead: 6, pitch: pitch)
    _ = plan.scrolled(minX: 0, width: screen)
    if warm { while plan.warmNext() != nil {} }
    let end = Double(count) * pitch + 12 - screen
    let step = speed / 120
    var x = 0.0, dir = 1.0, maxTouched = 0, builds = 0, frames = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<40 {   // 20 round trips
        while true {
            x += dir * step
            if x >= end { x = end } else if x <= 0 { x = 0 }
            let c = plan.scrolled(minX: x, width: screen)
            maxTouched = max(maxTouched, c.meterOn.count + c.meterOff.count)
            builds += c.build.count
            frames += 1
            if x == end || x == 0 { break }
        }
        dir = -dir
    }
    let us = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1000 / Double(frames)
    return (maxTouched, builds, frames, us)
}
for (name, pitch, screen) in [("Mixer", 164.0, 1000.0)] {
    for speed in [3000.0, 12000.0] {
        let w = fling(name, pitch: pitch, screen: screen, speed: speed, warm: true)
        let cold = fling(name, pitch: pitch, screen: screen, speed: speed, warm: false)
        let cap = Int((speed / 120 / pitch).rounded(.up)) * 2 + 2
        print(String(format: "mixer scroll %@ %.0f pt/s, 108 strips: %d frames, ≤ %d strips' meters change a frame, %d built mid-scroll warm (%d cold, first pass only), %.2f µs a frame (%.4f %% of a 120 Hz frame)",
                     name, speed, w.frames, w.maxTouched, w.builds, cold.builds, w.usPerFrame, w.usPerFrame / 8333 * 100))
        if w.builds != 0 { print("  FAIL a warm mixer built a strip mid-scroll"); failed.append("warm") }
        if w.maxTouched > cap { print("  FAIL \(w.maxTouched) strips changed in one frame (most \(cap))"); failed.append("touched") }
        if cold.builds > 108 { print("  FAIL a strip was built twice"); failed.append("twice") }
        if w.usPerFrame > 8333 * 0.02 { print("  FAIL the scroll path takes over 2 % of a frame"); failed.append("frame") }
    }
}
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/types.swift" "$app/Model/AudioTrackInput.swift" "$app/Model/PluginSlotRules.swift" "$app/Model/MixerModel.swift" "$app/Model/ScrollSpan.swift" \
  "$app/Tests/MixerSelfTest.swift" "$work/main.swift" -o "$work/mixer"
"$work/mixer"
# Trackpad two-finger scroll (R MIXER SCROLL): the first small step decides the axis from its
# speed, so the content never waits; both mixer ScrollViews bounce only where they scroll.
{
  echo "import Foundation"
  awk '/^enum ScrollAxisLock/,/^}/' "$app/UI/AxisLockedScroll.swift" | awk '/static func inverted/{skip=1} skip&&/^    }/{skip=0;next} !skip'
  cat <<'SWIFT'
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL " + m) } }
expect(ScrollAxisLock.axis(for: CGPoint(x: 0.5, y: 0.2), velocity: CGPoint(x: 300, y: 40)) == .horizontal
       && ScrollAxisLock.axis(for: CGPoint(x: 0.1, y: 0.6), velocity: CGPoint(x: -30, y: 250)) == .vertical,
       "a trackpad scroll's first step decides its axis from its speed")
expect(ScrollAxisLock.axis(for: .zero, velocity: CGPoint(x: 5, y: 5)) == nil, "a scroll barely moving waits for the axis")
expect(ScrollAxisLock.axis(for: CGPoint(x: 30, y: 2), velocity: CGPoint(x: 0, y: 900)) == .horizontal, "travel past the dead zone decides by travel")
expect(ScrollAxisLock.locked(CGPoint(x: 80, y: 33), start: CGPoint(x: 20, y: 10), axis: .horizontal) == CGPoint(x: 80, y: 10), "the other axis is held")
expect(ScrollAxisLock.keepsTracking(gestureActive: true, dragging: false, decelerating: false, touching: false),
       "an active two-finger indirect pan keeps its locked axis without a glass touch")
expect(ScrollAxisLock.keepsTracking(gestureActive: false, dragging: false, decelerating: true, touching: false),
       "a coasting scroll keeps its axis")
expect(!ScrollAxisLock.keepsTracking(gestureActive: false, dragging: false, decelerating: false, touching: false),
       "a completed gesture releases its axis")
print("mixer axis lock: \(bad == 0 ? "pass" : "FAIL")")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/axis.swift"
"$swiftc" "$work/axis.swift" -o "$work/axis" && "$work/axis" || fail=1
n=$(grep -c "\.bouncesOnlyWhereItScrolls()" "$app/UI/MixerStripParts.swift" || true)
[ "$n" -ge 2 ] || { echo "  FAIL the mixer's strip row and master scroll must bounce only where they scroll ($n of 2)"; fail=1; }
grep -q "guard let self, !self.clamping else { return }" "$app/UI/AxisLockedScroll.swift" || { echo "  FAIL the axis lock must skip the KVO its own clamp causes"; fail=1; }
grep -q "let panActive = gesture == .began || gesture == .changed" "$app/UI/AxisLockedScroll.swift" || { echo "  FAIL the axis lock must preserve indirect two-finger pan state"; fail=1; }
grep -q 'guard !feedScheduled else { return }' "$app/UI/ShownScrollBar.swift" || { echo "  FAIL trackpad offsets must coalesce scrollbar layer updates"; fail=1; }
grep -Fq 's.observe(\.contentOffset, options: [.new]) { [weak self] _, _ in self?.feedLater() }' "$app/UI/ShownScrollBar.swift" || { echo "  FAIL passive contentOffset observation must be coalesced"; fail=1; }
grep -q 'update(from: s)' "$app/UI/ShownScrollBar.swift" || { echo "  FAIL direct scrollbar dragging must update its thumb immediately"; fail=1; }
n=$(grep -c "\.noPointerHover()" "$app/UI/MixerStripParts.swift" || true)
[ "$n" -ge 2 ] || { echo "  FAIL the strip row and master scroll must have no pointer hover effects ($n of 2)"; fail=1; }
# R POINTER REST: a trackpad / mouse scroll slides the strips under a resting pointer. While it
# (and its coast) moves, the content takes no hit tests, so no knob, key or fader under the pointer
# is hovered, claimed and dropped frame after frame; a finger pan or a settled coast lets hover back.
# The window's hover watcher skips reports that carry no move.
{
  echo "import Foundation"
  awk '/^enum PointerScrollRestRule/,/^}/' "$app/UI/AxisLockedScroll.swift"
  awk '/^enum PointerMoveRule/,/^}/' "$app/UI/ToolCursor.swift"
  cat <<'SWIFT'
var bad = 0
func expect(_ ok: Bool, _ m: String) { if !ok { bad += 1; print("  FAIL " + m) } }
expect(PointerScrollRestRule.isPointer(touches: 0), "a pan with no touch on the glass is a pointer scroll")
expect(!PointerScrollRestRule.isPointer(touches: 2), "a two-finger pan on the glass is not a pointer scroll")
expect(!PointerScrollRestRule.settled(panActive: true, decelerating: false), "hover stays off while the fingers scroll")
expect(!PointerScrollRestRule.settled(panActive: false, decelerating: true), "hover stays off through the coast")
expect(PointerScrollRestRule.settled(panActive: false, decelerating: false), "hover comes back once the scroll settles")
expect(PointerScrollRestRule.recheck > 0 && PointerScrollRestRule.recheck <= 0.1, "a settled coast lets hover back within 0.1 s")
let p = CGPoint(x: 100, y: 80)
expect(!PointerMoveRule.isMove(state: .changed, to: p, from: p, flags: 0, lastFlags: 0), "a hover report at the same spot with the same keys is no move")
expect(PointerMoveRule.isMove(state: .changed, to: CGPoint(x: 101, y: 80), from: p, flags: 0, lastFlags: 0), "a real pointer move is worked on")
expect(PointerMoveRule.isMove(state: .changed, to: p, from: p, flags: 1 << 20, lastFlags: 0), "a modifier change at the same spot is worked on")
expect(PointerMoveRule.isMove(state: .began, to: p, from: p, flags: 0, lastFlags: 0), "the pointer arriving is always worked on")
print("mixer pointer rest: \(bad == 0 ? "pass" : "FAIL")")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/rest.swift"
"$swiftc" "$work/rest.swift" -o "$work/rest" && "$work/rest" || fail=1
grep -q 'func noPointerHover() -> some View { modifier(PointerScrollRest()) }' "$app/UI/AxisLockedScroll.swift" || { echo "  FAIL noPointerHover must rest hover while a pointer scroll moves"; fail=1; }
grep -q 'content.allowsHitTesting(!box.sliding)' "$app/UI/AxisLockedScroll.swift" || { echo "  FAIL a sliding pointer scroll must switch the content's hit tests off"; fail=1; }
grep -q 'guard PointerMoveRule.isMove(' "$app/UI/ToolCursor.swift" || { echo "  FAIL the window hover watcher must skip reports that carry no move"; fail=1; }
# A drag across strips (plug-in slot, clip tile) redraws the boxes it touches, never every strip:
# no strip part may watch the shared drag object itself.
! grep -q "@ObservedObject private var cross = MixerSlotDrag.shared" "$app/UI/MixerPluginSlots.swift" || { echo "  FAIL plug-in slot boxes must watch their own SlotDragWatch, not the shared drag"; fail=1; }
! grep -q "@ObservedObject private var drag = MixerClipDrag.shared" "$app/UI/MixerStripParts.swift" || { echo "  FAIL clip tiles must watch their own ClipTileWatch, not the shared drag"; fail=1; }
! grep -q "@Published private(set) var source\|@Published private(set) var target" "$app/UI/MixerSlotDrag.swift" || { echo "  FAIL the slot drag must not publish to every box"; fail=1; }
! grep -q "@Published private(set) var sourceTrack\|@Published private(set) var targetTrack" "$app/UI/MixerClipDrag.swift" || { echo "  FAIL the clip drag must not publish to every tile"; fail=1; }
# R MIXER DRAG: a slot dragged across a 64-strip mixer changes at most two boxes' looks a step.
{
  echo "import Foundation"
  cat "$app/Model/PluginSlotRules.swift" | sed -n '1,$p' | grep -v "^import"
  echo "enum MixerSlotDrag { struct Source: Equatable { var track: UUID; var section: PluginSlotDrop.Section; var position: Int } }"
  awk '/^struct SlotDragLook/,/^}/' "$app/UI/MixerSlotDrag.swift"
  cat <<'SWIFT'
let tracks = (0..<64).map { _ in UUID() }
let sections: [PluginSlotDrop.Section] = [.midiFX, .audioFX]
func looks(_ src: MixerSlotDrag.Source?, _ t: PluginSlotDrop.Spot?) -> [SlotDragLook] {
    tracks.flatMap { tr in sections.map { SlotDragLook.of(track: tr, section: $0, source: src, target: t, verdict: .accepts) } }
}
let src = MixerSlotDrag.Source(track: tracks[0], section: .audioFX, position: 1)
var last = looks(src, nil), worst = 0, bad = 0
for i in 1..<64 {
    for pos in 0..<3 {
        let now = looks(src, PluginSlotDrop.Spot(track: tracks[i], section: .audioFX, position: pos))
        worst = max(worst, zip(last, now).filter { $0 != $1 }.count)
        last = now
    }
}
if worst > 3 { bad += 1; print("  FAIL a drag step changed \(worst) boxes (most 3: the old target, the new one, the source)") }
let idle = looks(nil, nil).filter { $0 != .idle }.count
if idle != 0 { bad += 1; print("  FAIL \(idle) boxes look dragged with no drag") }
print("R MIXER DRAG: 64 strips, 128 slot boxes; at most \(worst) change per drag step (was all 128): \(bad == 0 ? "pass" : "FAIL")")
exit(bad == 0 ? 0 : 1)
SWIFT
} > "$work/drag.swift"
"$swiftc" "$work/drag.swift" -o "$work/drag" && "$work/drag" || fail=1
grep -q "LaneFences.fences(inWindow)" "$app/Editors/TwoFingerGestures.swift" || { echo "  FAIL the lanes' recognizers must keep out of fenced docks"; fail=1; }
grep -B3 -A3 "keyFocusArea(.mixer)" "$app/UI/RootView.swift" | grep -q "fencesLaneScrolls()" || { echo "  FAIL the mixer dock must fence the lanes' scrolls out"; fail=1; }

# No built-in Console E UI or per-channel processor may return.
[ ! -e "$app/UI/AltConsoleE.swift" ] || { echo 'FAIL obsolete Console E UI'; fail=1; }
! grep -Eq 'ConsoleEProcessor|channelEActive' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift" || { echo 'FAIL implicit Console E processor'; fail=1; }
! grep -Eq 'AltConsoleESection|consoleToggle|consoleDefault' "$app/UI/AltMixer.swift" || { echo 'FAIL obsolete mixer section'; fail=1; }
# Always-shown scroll bars: the strips' row (both ways) and the master column (up / down). The
# boxes are @State (a scroll never redraws the scroller), the row's own indicators are off.
sp="$app/UI/MixerStripParts.swift"
n=$(grep -c "@State private var bar[XY] = ScrollSpanBox()" "$sp" || true)
[ "$n" = 3 ] || { echo "  FAIL the strip row and the master keep their scroll bar boxes in @State ($n of 3)"; fail=1; }
n=$(grep -c "ShownScrollBar(box: bar[XY], axis:" "$sp" || true)
[ "$n" = 3 ] || { echo "  FAIL the mixer shows a sideways and an up / down bar for the strips and one for the master ($n of 3)"; fail=1; }
n=$(grep -c "feedsScrollBars(" "$sp" || true)
[ "$n" = 2 ] || { echo "  FAIL both mixer scroll views feed their bars ($n of 2)"; fail=1; }
! grep -q "showsIndicators: true" "$sp" || { echo "  FAIL the mixer's fading indicators are replaced by the shown bars"; fail=1; }
! grep -q "@Published var span\b\|@StateObject private var bar" "$sp" "$app/UI/ShownScrollBar.swift" || { echo "  FAIL a scroll bar box must not redraw its owner"; fail=1; }
# The bar takes real presses only (touchesBegan: a trackpad scroll never reaches it), and is
# layer-drawn: its box never publishes, the thumb moves straight from the scroll.
grep -q "override func touchesBegan" "$app/UI/ShownScrollBar.swift" && ! grep -q "UIPanGestureRecognizer\|DragGesture" "$app/UI/ShownScrollBar.swift" \
  || { echo "  FAIL a trackpad scroll over a scroll bar must never grab its thumb (real presses only)"; fail=1; }
if awk '/^final class ScrollSpanBox/,/^}/' "$app/UI/ShownScrollBar.swift" | grep -n "@Published\|ObservableObject"; then
  echo "  FAIL ScrollSpanBox publishes (every scroll step would redraw the bars through SwiftUI)"; fail=1
fi
# Moving meters in the mixer, the track headers and the Fader dock are layer-drawn
# (UI/LayerMeters.swift): none of their SwiftUI views watches a ChannelMeter, so a meter tick
# never redraws SwiftUI (build 68 CPU reports: the per-tick view-graph work was most of the load).
for spec in "AltShell:AltMeterLadder" "AltShell:AltClipLamp" "MeterLeaves:MeterLEDBar"; do
  f=${spec%%:*}; v=${spec##*:}
  if awk "/struct $v[:<]/,/^}/" "$app/UI/$f.swift" | grep -n "@ObservedObject var meter"; then
    echo "  FAIL UI/$f.swift: $v redraws SwiftUI per meter tick (use the layer meters, UI/LayerMeters.swift)"; fail=1
  fi
done
grep -q "moveLayerViews()" "$app/UI/DisplayClock.swift" || { echo "  FAIL ChannelMeter must move its layer views when it publishes"; fail=1; }
[ "$fail" = 0 ] || { echo "mixer: source rules failed"; exit 1; }
echo "mixer: source rules passed"

# Indirect scroll must bypass manual axis correction; labels leave their space to the faders.
grep -Fq 'if pointer && !inverted {' "$app/UI/AxisLockedScroll.swift" || { echo "FAIL missing indirect native scroll fast path"; exit 1; }
grep -Fq 'guard tracking, !clamping, !pointer || inverted else { return }' "$app/UI/AxisLockedScroll.swift" || { echo "FAIL indirect scroll offset can be rewritten"; exit 1; }
grep -Fq '.font(PrecisionHUD.digits(10)).foregroundStyle(paletteWatch.textPrimary)' "$app/UI/AltMixer.swift" || { echo "FAIL mixer dB footer is not compact"; exit 1; }

# R MIXER ALIGN: exercise the metrics above through the actual view wiring.
strip="$app/UI/AltMixer.swift"
vca="$app/UI/MixerVCAStrips.swift"
grep -Fq 'hasClipRow: layout.hasClipRow' "$strip" &&
grep -Fq 'a.hasClipRow == b.hasClipRow' "$strip" &&
grep -Fq 'Color.clear.frame(height: MixerStripMetrics.clipHeight)' "$strip" &&
grep -Fq 'sendRow(i).frame(height: MixerStripMetrics.sendHeight)' "$strip" &&
grep -Fq 'Color.clear.frame(height: MixerStripMetrics.sendSectionHeight)' "$strip" &&
grep -Fq '.frame(height: MixerStripMetrics.panHeight)' "$strip" &&
grep -Fq 'MixerStripMetrics.automationWidth(stripWidth: stripWidth, inset: inset)' "$strip" &&
grep -Fq 'MixerAutomationFace(mode: mode, stripWidth: AltMixerView.stripWidth' "$strip" &&
grep -Fq 'MixerAutomationFace(mode: mode, stripWidth: Self.width' "$vca" &&
! grep -Fq 'width: 120, height: 30' "$strip" || {
    echo "FAIL mixer strip alignment or automation width wiring"; exit 1;
}
grep -Fq 'static let keyTouchHeight: CGFloat = 44' "$strip" &&
grep -Fq 'frame(width: AltStrip.keyTouchWidth, height: AltStrip.keyTouchHeight)' "$strip" &&
grep -Fq 'touchWidth: AltStrip.keyTouchWidth' "$strip" &&
grep -Fq 'Menu("Channel switches")' "$app/UI/MixerStripParts.swift" || {
    echo "FAIL mixer switch touch envelope or alternate channel menu"; exit 1;
}
echo "mixer strip alignment: pass"
