#!/bin/sh
# Create New Track on Linux (no Xcode), Model/NewTrackPlan.swift:
#   rules  Tests/NewTrackSelfTest.swift's pure checks (R NEW TRACK): Number of Tracks takes any
#          count from 1 up with no upper limit, Mono / Stereo inputs and Ascending, names numbered on;
#   source + and Alternate's + Add Track open Create New Track; the MIDI, Audio and Sequencer cards
#          and their ••• options pages are there; creating is one edit (one undo step); a new MIDI
#          track never has an empty instrument slot; the self-test runs on device;
#   CPU    planning 10,000 tracks' names and inputs (once per Create, never per frame) must take
#          under one 60 Hz frame; a Number of Tracks keystroke under 2 % of a core even every frame.
# Usage: tools/newtrack/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
fail=0
need() { grep -q -- "$2" "$app/$1" || { echo "  FAIL $3"; fail=1; }; }

# Source rules.
n=$(grep -c "NewTrackButton {" "$app/UI/TracksAreaView.swift" || true)
[ "$n" -ge 2 ] || { echo "  FAIL + and Alternate's + Add Track must both open Create New Track (found $n)"; fail=1; }
grep -q "addTrackMenu" "$app/UI/TracksAreaView.swift" && { echo "  FAIL the old + menu is back beside Create New Track"; fail=1; }
need UI/TracksAreaView.swift ".tourSpot(.addTrack)" "the Get Started tour must still point at +"
need UI/NewTrackPanel.swift "card(.midi" "the MIDI card is missing"
need UI/NewTrackPanel.swift "card(.audio" "the Audio card is missing"
need UI/NewTrackPanel.swift "card(.sequencer" "the Sequencer card is missing"
need UI/NewTrackPanel.swift "Number of Tracks" "Number of Tracks is missing"
need UI/NewTrackPanel.swift "keyboardType(.numberPad)" "Number of Tracks must type with the number pad"
need UI/NewTrackPanel.swift "case .midi: midiOptions" "the MIDI options page is missing"
need UI/NewTrackPanel.swift "case .audio: audioOptions" "the Audio options page is missing"
need UI/NewTrackPanel.swift "case .sequencer: sequencerOptions" "the Sequencer options page is missing"
need UI/NewTrackPanel.swift "StockCatalog.folders(.instrument" "Patch / Instrument must list Danger Audio's folders first"
need UI/NewTrackPanel.swift "ForEach(developerFolders)" "Patch / Instrument must list AUv3 instruments by developer"
need UI/NewTrackPanel.swift "Stereo Out (master track)" "Stereo Out must stay reachable from +"
need UI/NewTrackPanel.swift "Patches, Loops, Samples" "Patches, Loops, Samples… must open the Library"
need Model/Session+NewTracks.swift 'edit("Add \\(type.counted(n).lowercased())")' "every new track must land in ONE edit (one undo step)"
need Model/Session+NewTracks.swift "if t.instrument == nil { t.instrument = InstrumentSlot(source: Session.defaultInstrument) }" "a new MIDI track must never have an empty instrument slot"
need Model/Session+NewTracks.swift "focusTrack(first)" "the first new track must be focused"
need Tests/SelfTest.swift "newTrackRegressions(check)" "R NEW TRACK must run in the on-device self-test"
grep -q "\.prefix(10\|min(.*count.*99\|upTo: 99\|maxTracks" "$app/Model/NewTrackPlan.swift" "$app/Model/Session+NewTracks.swift" "$app/UI/NewTrackPanel.swift" && { echo "  FAIL Number of Tracks must have no upper limit"; fail=1; }

{
  echo "import Foundation"
  awk '/^enum InputChannels/,/^}/' "$app/Model/AudioTrackInput.swift"
  sed '1,2d' "$app/Model/NewTrackPlan.swift"
  awk '/^enum NewTrackSelfTest/,/^}/' "$app/Tests/NewTrackSelfTest.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
NewTrackSelfTest.run { ok, m in if ok { passed += 1 } else { failed.append(m) } }

// CPU: planning 10,000 tracks (names + inputs) runs once per Create: it must fit in one 60 Hz
// frame. A keystroke in the field, as percent of one core if typed every frame.
func ms(_ runs: Int, _ body: () -> Int) -> Double {
    var sink = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<runs { sink &+= body() }
    if sink == -1 { print("?") }
    return Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e6 / Double(runs)
}
func pct(_ runs: Int, _ body: () -> Int) -> Double {
    var sink = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<runs { sink &+= body() }
    let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9 / Double(runs)
    if sink == -1 { print("?") }
    return secs * 60 * 100
}
let plan = ms(20) {
    NewTrackNames.numbered("AUDIO", from: 1, count: 10_000).count
    + NewTrackInputs.plan(count: 10_000, format: .mono, first: .left, ascending: true, deviceChannels: 2).count
}
var text = "1"
let field = pct(20000) { text = NewTrackCount.step(text, by: 1); return NewTrackCount.value(NewTrackCount.sanitize(text + "x")) }
print(String(format: "newtrack CPU: planning 10,000 tracks %.2f ms once (a 60 Hz frame is 16.7 ms), a keystroke %.5f %% of a core even every frame", plan, field))
if !(plan < 16.7 && field < 2) { failed.append("Create New Track: planning 10,000 tracks must fit in a frame and a keystroke stay under 2 % of a core") } else { passed += 1 }
print("newtrack: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/newtrack" 2>&1 | grep -v warning || true
"$work/newtrack" || fail=1
exit $fail
