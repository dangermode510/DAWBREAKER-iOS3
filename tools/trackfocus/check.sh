#!/bin/sh
# Track focus on Linux (no Xcode), Model/TrackFocus.swift:
#   rules  Tests/TrackFocusSelfTest.swift's pure checks (R TRACK FOCUS): search by number and
#          name, rows in view, the one-track view (Select Track), the scroll that reveals a track,
#          Select mode taps (the focus stays on the first track picked), two fingers over the
#          headers stepping the focus one track per touch, only while the rows are shrunk (HeaderFocusScroll,
#          TracksAreaFit.headersStepFocus), how the Tracks area fits
#          the room the windows leave it (TracksAreaFit: full, shared row limit, focus strip);
#   source the Select key is in the Tracks area toolbar, the header icon opens TrackIconMenu,
#          new tracks are focused, the mixer scrolls to revealed tracks without watching the session;
#   CPU    what a search keystroke, a reveal and the one-track test cost on a 1,000-track
#          project, percent of one core if done every frame at 60 Hz; against the 2 % limit.
# Usage: tools/trackfocus/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
fail=0

# Source rules.
n=$(grep -c "Self.selectKeyIcon" "$app/UI/TracksAreaView.swift" || true)
[ "$n" -ge 1 ] || { echo "  FAIL the Select key must be in the Tracks toolbar"; fail=1; }
n=$(grep -c "TrackIconMenu(track: track)" "$app/UI/TracksHeaderRow.swift" || true)
[ "$n" -ge 1 ] || { echo "  FAIL the header's track icon must open TrackIconMenu (found $n)"; fail=1; }
grep -q "focusTrack(t.id)" "$app/Model/Session+Tracks.swift" || { echo "  FAIL new tracks must be focused (Session.addTrack / addInstrumentTrack)"; fail=1; }
grep -q "trackReveal.\$serial" "$app/UI/MixerStripParts.swift" || { echo "  FAIL the mixer must scroll to a revealed track"; fail=1; }
grep -q "TrackSearchKey()" "$app/UI/TracksAreaView.swift" || { echo "  FAIL track search key missing above the track headers"; fail=1; }
# Plain selection is not a reveal; the view may scroll only on real geometry changes.
grep -Fq "focusTrack(id, reveal: false)" "$app/Model/TrackSelection.swift" || { echo "  FAIL ordinary header taps must not request a reveal"; fail=1; }
grep -Fq 'onChange(of: session.selectedChannelID)' "$app/UI/TracksAreaView.swift" && { echo "  FAIL arrangement must not auto-scroll on header selection"; fail=1; }
grep -Fq 'guard box.areaHeight != area || box.rowsViewHeight != rowsHeight else { return }' "$app/UI/TracksAreaView.swift" || { echo "  FAIL arrangement reveal must require genuine geometry change"; fail=1; }
grep -Fq 'project.tracks.isEmpty && !showMasterTrack ? nil : project.laneHeight' "$app/Model/Session+TrackFocus.swift" || { echo "  FAIL arrangement fit must use the project's shared height"; fail=1; }
grep -Fq 'for i in tracks.indices where tracks[i].laneHeight > limit' "$app/Model/Session+TrackFocus.swift" || { echo "  FAIL all rows must obey the same viewport limit"; fail=1; }
grep -Fq 'master.laneHeight = (fit ?? tracksFit).drawnLaneHeight(master.laneHeight)' "$app/Model/Session+TrackFocus.swift" || { echo "  FAIL Stereo Out must obey the same viewport limit"; fail=1; }
grep -Fq 'if reveal { revealTrack(id) }' "$app/Model/Session+TrackFocus.swift" || { echo "  FAIL explicit track navigation must still reveal the track"; fail=1; }
grep -q "SoloAllKey(anySolo: session.anySolo" "$app/UI/TracksAreaView.swift" || { echo "  FAIL Solo All key missing above the track headers"; fail=1; }
grep -q 'case "Solo Off (all tracks)": session.clearAllSolos()' "$app/UI/Shortcuts.swift" || { echo "  FAIL Ctrl-Opt-Cmd-S must turn every solo off"; fail=1; }
grep -q "MuteAllKey(anyMute: session.anyMute" "$app/UI/TracksAreaView.swift" || { echo "  FAIL Mute All key missing beside Solo All above the track headers"; fail=1; }
grep -q 'case "Mute / Unmute (all tracks)": session.toggleMuteAll()' "$app/UI/Shortcuts.swift" || { echo "  FAIL Ctrl-Opt-Cmd-M must mute or unmute every track"; fail=1; }
grep -q "if !fit.strip {" "$app/UI/TracksAreaView.swift" || { echo "  FAIL the focus strip must hide the function buttons (both themes)"; fail=1; }
n=$(grep -c "let fold = session.foldArrangeRows(fit)" "$app/UI/TracksAreaView.swift" || true)
[ "$n" -ge 2 ] || { echo "  FAIL headers and lanes must both draw the fitted rows (found $n)"; fail=1; }
grep -q "let drawn = drawnArrangeTracks(fit)" "$app/Model/Session+StackFold.swift" || { echo "  FAIL the drawn rows (foldArrangeRows) must start from drawnArrangeTracks"; fail=1; }
for f in Model/RegionSelection.swift Model/TrackReorder.swift Model/Session+TrackFocus.swift; do
  grep -q "drawnArrangeTracks" "$app/$f" || { echo "  FAIL $f must lay rows out from drawnArrangeTracks"; fail=1; }
done
grep -q "tracksMinimum = CGFloat(TracksAreaFit.minimumArea)" "$app/Model/Session+Layout.swift" || { echo "  FAIL the docks must leave the Tracks area room for the focus strip"; fail=1; }
grep -q "focusStep: { n in session.stepTrack(by: n) }" "$app/UI/TracksAreaView.swift" || { echo "  FAIL two fingers over the track headers must step the focus (TracksGestures.focusStep)"; fail=1; }
grep -q "case .up, .down: stepTrack(by:" "$app/Model/Session+KeyFocus.swift" || { echo "  FAIL ↑ / ↓ and the header scroll must share Session.stepTrack(by:)"; fail=1; }
grep -q "if stepping, let step = parent.focusStep" "$app/UI/TracksGestures.swift" || { echo "  FAIL TracksGestures must turn header scrolls into focus steps"; fail=1; }
grep -q "stepsFocus: fit.headersStepFocus" "$app/UI/TracksAreaView.swift" || { echo "  FAIL two fingers over the headers must step the focus only while the rows are shrunk"; fail=1; }
grep -q "scrollTracks(dy: dy, areaHeight: geo.size.height, fit: fit)" "$app/UI/TracksAreaView.swift" || { echo "  FAIL two fingers over full-height headers must scroll the rows"; fail=1; }
grep -q "velocityLaneOpen" "$app/Model/Session.swift" "$app/Editors/PianoRollView.swift" && { echo "  FAIL the velocity lane never disappears (fold only)"; fail=1; }
grep -Eq "if editorOpen && !oldValue.*velocityLaneFolded = true" "$app/Model/Session.swift" || { echo "  FAIL opening the editor must fold the velocity lane"; fail=1; }

{
  echo "import Foundation"
  awk '/^enum LaneHeights /,/^}/' "$app/Model/Timeline.swift"
  sed '1,2d' "$app/Model/TrackFocus.swift"
  awk '/^enum TrackFocusSelfTest/,/^}/' "$app/Tests/TrackFocusSelfTest.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
TrackFocusSelfTest.run { ok, m in if ok { passed += 1 } else { failed.append(m) } }

// CPU: 1,000 tracks.
let rows = (0..<1000).map { TrackSearch.Row(id: UUID(), number: $0 + 1, name: "TRACK \($0 + 1) Café") }
let heights = (0..<1000).map { _ in 106.0 }
func pct(_ runs: Int, _ body: () -> Int) -> Double {
    var sink = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<runs { sink &+= body() }
    let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / Double(runs)
    if sink == -1 { print("?") }
    return secs * 60 * 100
}
_ = pct(20) { TrackSearch.matches("tr", in: rows).count }
let search = pct(200) { TrackSearch.matches("track 5", in: rows).count }
let reveal = pct(2000) { TrackRows(heights: heights, view: 600).reveal(999, from: 0).map { Int($0) } ?? 0 }
let single = pct(2000) { TrackRows(heights: heights, view: 70).showsSingle(at: 5000) ? 1 : 0 }
var area = 64.0
let fit = pct(20000) { area = area > 700 ? 64 : area + 1; return TracksAreaFit.fit(area: area, bars: 73, lane: 106, extra: 2).strip ? 1 : 0 }
var hs = HeaderFocusScroll()
let header = pct(20000) { hs.reset(); return hs.moved(-31) }
print(String(format: "trackfocus CPU (1,000 tracks, every frame at 60 Hz): search %.3f %%, reveal %.4f %%, one-track test %.4f %%, area fit %.5f %%, header scroll step %.5f %% of a core", search, reveal, single, fit, header))
if !(search < 2 && reveal < 2 && single < 2 && fit < 2 && header < 2) { failed.append("track focus work must stay under 2 % of a core even every frame on 1,000 tracks") } else { passed += 1 }
print("trackfocus: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/trackfocus" 2>&1 | grep -v warning || true
"$work/trackfocus" || fail=1
exit $fail
