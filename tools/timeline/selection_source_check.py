"""Arrangement selection wiring: guards in real tap, drag and viewport entry points."""
from pathlib import Path
import sys
app = Path(sys.argv[1])
def src(path):
    return (app / path).read_text()
area = src("UI/TracksAreaView.swift")
lane = src("UI/TracksLane.swift")
clip = src("UI/TracksRegionView.swift")
selection = src("Model/RegionSelection.swift")
links = src("Model/SelectionLinks.swift")
session = src("Model/Session.swift")
layout = src("Model/Session+TrackFocus.swift")
edge = src("Model/EdgeScroll.swift")
press = src("UI/ToolCursor.swift")
gestures = src("UI/TracksGestures.swift")
checks = {
    "lasso uses stationary editing viewport": area.index(".coordinateSpace(name: RubberBandDrag.space)") > area.index(".modifier(ArrangeShift(scroll: scroll, anchorBeat: page.anchorBeat"),
    "selection anchor is in song beats, physical heading from visible finger": "SongFinger.point(start, beats: beats" in edge and "finger.x - startFinger.x" in edge and "finger.y - startFinger.y" in edge,
    "edge scroll remains on physical selection heading": "EdgeScroller.shared.follow(finger: s.finger, heading: s.heading" in lane,
    "tap guard survives all fingers lifting": "PressDown.rollWasMultiTouch" in lane and "rollMultiSequence = rollSequence" in press and "PressDown.pressedLately" in lane,
    "clip taps, double taps and empty lane taps obey same guard": clip.count("RubberBandDrag.mayTap(session)") >= 2 and "guard RubberBandDrag.mayTap(session)" in lane and "guard RubberBandDrag.mayTap(session)" in area,
    "late range-end cannot become a tap": "session.rubberBandPressAt != PressDown.downAt" in lane and "session.rubberBandCancelled = true // finished" in lane,
    "pinch and manual scroll cancel selection ownership immediately": area.count("if on { RubberBandDrag.interrupt(session) }") == 4,
    "scroll cancellation restores exact old set and primary": "session.rubberBandRestore = (session.selectedRegionIDs, session.selectedRegionID)" in lane and "restoring: old.ids, primary: old.primary" in lane,
    "abandoned drag with no onEnded retires owner": "cancelAbandoned(session, lane: track.id)" in lane and "cancelAbandoned(session, lane: nil)" in area and "live.pressAt == pressAt" in lane,
    "more than one selected clip inhibits implicit focus reveal on resize": "box.preservesSelectionViewport || session.laneSelect != nil || session.selectedRegionIDs.count > 1" in area and "session.trackRows.clamped(session.scrollY)" in area,
    "shift pick and group direct hit preserve viewport through focus": "preserveArrangeViewport: adding" in clip and "preserveArrangeViewport: session.groupSelection(containing: region.id) != nil" in clip and "preserveArrangeViewport: true" in selection,
    "selection viewport guard survives real focus changes": "arrangeScroll.preservesSelectionViewport = preserveArrangeViewport" in session and "preserveArrangeViewport: preserveArrangeViewport" in links,
    "explicit navigation still reveals the track": "arrangeScroll.preservesSelectionViewport = false" in layout and "trackRows.reveal(i, from: scrollY)" in layout,
    "Catch waits for range or ordinary grace period": "let paused = rangeActive || !session.arrangeFollowPause.following()" in area and "arrangeFollowPause.scrolled()" in selection,
    "one finger catches a previous glide before selection": "lastFingerCount == 0 && !f.isEmpty { momentum.touched() }" in gestures,
    "trackpad click stops glide before another pan": "guard !PressDown.isDown else { self.momentum.touched(); return }" in gestures,
    "manual pan remains intentional": "BeatMap.scrollAfterPan(start: session.scrollBeats" in area and "scrollTracks(dy: dy, areaHeight: size.height" in area,
}
for name, ok in checks.items():
    print(("PASS " if ok else "FAIL ") + name)
print(f"Arrangement selection source: {sum(checks.values())}/{len(checks)}")
sys.exit(0 if all(checks.values()) else 1)
