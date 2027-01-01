#!/bin/sh
# The New Tape pop-up (Projects page) on Linux (no Xcode):
#  1. the Swift files this touches parse;
#  2. the plan's rules (Model/NewProjectPlan.swift: typed tempo, 20…400, beats per bar 1…16,
#     blank name = first free Untitled, taken names refused, tempo / key / scale / metre into
#     the song, a template's values filling the fields) run Tests/NewTapeSelfTest.swift against
#     stand-ins for the model types (tools/templates/stubs.swift);
#  3. the sources keep the pop-up, its fields and CREATE PROJECT whole.
# Making real projects (tracks, instruments, save, no undo steps) is R NEW TAPE on the iPad.
# Usage: tools/newtape/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

for f in Model/NewProjectPlan.swift Model/Session+Templates.swift UI/NewTapeWindow.swift UI/ProjectsView.swift \
         Tests/NewTapeSelfTest.swift Tests/SelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

{ echo "import Foundation"; awk '/^enum NewTapeSelfTest/,/^}/' "$app/Tests/NewTapeSelfTest.swift"; } > "$work/test.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
NewTapeSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("new tape: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$here/../templates/stubs.swift" "$app/Model/ProjectRename.swift" "$app/Model/NewProjectPlan.swift" \
  "$work/test.swift" "$work/main.swift" -o "$work/newtape"
"$work/newtape"

rule() { if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/ProjectsView.swift 'NewTapeWindow(isPresented: $newTapeOpen)' "NEW TAPE must open the pop-up"
rule UI/ProjectsView.swift 'session.createProject(plan)' "the pop-up must make the project through Session.createProject"
rule UI/ProjectsView.swift 'guard !deck.dubbing, !deck.packing else { return "Wait for the export to finish." }' "NEW TAPE must not replace a song while the deck exports"
rule Model/Session+Templates.swift 'if waitsForExport("CREATING A SONG") { return "Wait for the export to finish." }' "Session must refuse creation while exporting"
rule UI/ProjectsView.swift 'isPresented = false' "CREATE PROJECT must enter the newly created arrangement after saving"
rule UI/ProjectsView.swift 'newTapeOpen = false' "the New Tape dialog must close after creation"
rule UI/NewTapeWindow.swift '.focused($focus, equals: .name)' "the name field must take the typing"
rule UI/NewTapeWindow.swift 'DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { focus = .name }' "the name field must be typing as the pop-up opens"
rule UI/NewTapeWindow.swift 'row("Tempo", compact: compact)' "the pop-up must set the tempo"
rule UI/NewTapeWindow.swift 'row("Key", compact: compact)' "the pop-up must set the key and scale"
rule UI/NewTapeWindow.swift 'row("Time Signature", compact: compact)' "the pop-up must set the time signature"
rule UI/NewTapeWindow.swift 'Text("Add Audio Track")' "the pop-up must add audio tracks"
rule UI/NewTapeWindow.swift 'Text("Add MIDI Track")' "the pop-up must add MIDI tracks"
rule UI/NewTapeWindow.swift 'instrumentMenu(for: t.id)' "a MIDI track must pick its instrument"
rule UI/NewTapeWindow.swift 'Text("CREATE PROJECT")' "the pop-up must end with CREATE PROJECT"
# Creation now saves transactionally then delegates to the common startSong path.
# Test the actual path and ordering instead of the deleted inline clear/comment.
python3 - "$app" <<'PY'
from pathlib import Path
import sys
app = Path(sys.argv[1])
create = (app / "Model/Session+Templates.swift").read_text().split("func createProject(_ plan: NewProjectPlan)", 1)[1].split("/// Save As", 1)[0]
start = (app / "Model/Session+Files.swift").read_text().split("func startSong(_ p: Project)", 1)[1].split("// MARK:", 1)[0]
assert create.index('try store.save(song)') < create.index('startSong(song)')
assert start.index('history.clear()') < start.index('commit(p)')
print("new tape transactional save and common undo reset checks passed")
PY
if [ $fail -ne 0 ]; then exit 1; fi
echo "new tape checks: OK"
