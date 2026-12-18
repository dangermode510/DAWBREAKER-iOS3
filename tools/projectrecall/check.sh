#!/bin/sh
# A song comes back with everything (Model/ProjectRecall.swift) on Linux (no Xcode):
#  1. every hand-written `init(from decoder:)` reads back every field its type saves
#     (tools/projectrecall/decoders.py), so no setting is written and then lost on open;
#  2. compiles the view state, the plug-in hold and the autosave rule with Tests/ProjectRecallSelfTest.swift
#     (AutomationTarget / SnapValue stand-ins) and runs it, then times the autosave rule;
#  3. checks the sources keep the save / autosave / recovery paths whole.
# The full save → open → recover round trip with real plug-ins is R PROJECT RECALL on the iPad.
# Usage: tools/projectrecall/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-swiftc}
work=$(mktemp -d)
python3 "$here/decoders.py" "$app"

{
  echo "import Foundation"
  echo "enum AutomationTarget: Codable, Hashable { case volume, pan; case send(Int) }"
  echo "enum SnapValue: String, Codable { case main, line, bar"
  grep 'static let smartDefault' "$app/Model/Snap.swift"
  echo "}"
  echo "struct Project { func track(_ id: UUID) -> Int? { nil } }"
  awk '/^enum NoteVelocity/,/^}/' "$app/Model/NoteVelocity.swift"
  awk '/^enum DragEditMode/,/^}/' "$app/Model/DragEditMode.swift"
  awk '/^enum ZoomGrid/,/^}/' "$app/Model/Snap.swift"
  awk '/^struct ProjectViewState/,/^}/' "$app/Model/ProjectRecall.swift"
  awk '/^struct PluginHold/,/^}/' "$app/Model/ProjectRecall.swift"
  awk '/^struct AutosaveRule/,/^}/' "$app/Model/ProjectRecall.swift"
  awk '/^enum ProjectRecallSelfTest/,/^}/' "$app/Tests/ProjectRecallSelfTest.swift"
} > "$work/recall.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ProjectRecallSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("project recall: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
// CPU: every song change asks the rule whether to arm an autosave (a fader drag: 60 a second).
var rule = AutosaveRule()
let start = Date()
var armed = 0
for i in 0..<1_000_000 { if rule.changed(plugin: i & 7 == 0) { armed += 1 }; if i % 90 == 0 { _ = rule.due(dragging: false, songChanged: true) } }
let per = Date().timeIntervalSince(start) / 1_000_000
print(String(format: "autosave rule CPU: %.5f %% of one core at 60 changes a second (%d writes armed)", per * 60 * 100, armed))
if per * 60 * 100 > 0.01 { print("  FAIL the autosave rule costs too much"); exit(1) }
SWIFT
"$swiftc" -O "$work/recall.swift" "$work/main.swift" -o "$work/recall"
"$work/recall"

fail=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
none() { if grep -rq "$1" "$app/Model" "$app/UI"; then echo "  FAIL $2"; fail=1; fi; }
rule Model/Session.swift 'var project: Project { didSet { projectChanged() } }' "every change to the song must arm an autosave"
rule Model/Session.swift 'p.view = project.view' "undo must never change the song's view"
rule Model/Session+Files.swift 'engine.collectPluginStates(into: &p)' "save and autosave must carry every plug-in's live state"
rule Model/Session+Files.swift 'p.view = currentProjectView()' "save and autosave must carry the song's view"
rule Model/Session+Files.swift 'store.loadLatest(url)' "opening a song must open newer unsaved work"
rule Model/Session+Settings.swift 'self.appLeaving()' "leaving the app must save the song"
rule Model/Project.swift 'var view: ProjectViewState?' "the view must be saved with the song"
rule Model/Session+Files.swift 'arrangeSnap = SnapValue.smartDefault' "a new song must start the Tracks area on Smart snap"
rule Model/Session+Files.swift 'editorSnap = SnapValue.smartDefault' "a new song must start the piano roll on Smart snap"
rule Model/Session+Files.swift 'audioEditor.snap = SnapValue.smartDefault' "every song must open the audio editor on Smart snap"
rule Model/Session.swift 'var arrangeSnap: SnapValue = SnapValue.smartDefault' "the Tracks area must start on Smart snap"
rule Model/Session.swift 'var editorSnap: SnapValue = SnapValue.smartDefault' "the piano roll must start on Smart snap"
rule Model/AudioEditing.swift 'var snap: SnapValue = SnapValue.smartDefault' "the audio editor must start on Smart snap"
rule Engine/AudioEngine.swift 'held.keep(id, state: u.currentStateData()' "an AUv3 taken out of the graph must keep its state"
rule Engine/AudioEngine.swift 'held.keep(id, state: i.stateData()' "a stock plug-in taken out of the graph must keep its state"
rule Model/TrackSelection.swift 'let live = projectWithLiveStates()' "duplicated tracks must copy the plug-ins as they are now"
rule Model/Session+Rack.swift 'projectWithLiveStates().track(channelID)' "a saved chain must hold the plug-ins as they are now"
rule Tests/SelfTest.swift 'projectRecallRegressions(check)' "R PROJECT RECALL must run in the self-test"
rule Tests/ProjectRecallSelfTest.swift 'auv3RecallRegressions(check)' "R PROJECT RECALL must round-trip an external AUv3"
rule Model/Session+TrackWindows.swift 'watchExternalPluginWindows()' "an open AUv3 window must keep its state autosaved"
none 'scheduleAutosave(' "autosave is armed in one place (Session.projectChanged), not per call site"
[ $fail -eq 0 ] && echo "project recall sources: ok"
exit $fail
