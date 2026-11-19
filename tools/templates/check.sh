#!/bin/sh
# Templates, Save As… and new songs' names on Linux (no Xcode):
#  1. the Swift files this touches parse;
#  2. the template rules (Model/ProjectTemplates.swift: what each switch keeps, the file with
#     templateName and the six include switches, unlimited templates, one default) and the
#     name rules (ProjectRename.firstFree, copyProblem) run Tests/ProjectTemplateSelfTest.swift
#     against stand-ins for the model types (stubs.swift), then the strip is timed;
#  3. the sources keep the menu items, the window, the prompts and New Tape's naming whole.
# The real model, Save As… and New Project from a template are R PROJECT TEMPLATES on the iPad.
# Usage: tools/templates/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fail=0

for f in Model/ProjectTemplates.swift Model/Session+Templates.swift Model/ProjectRename.swift Model/Session+Files.swift \
         Model/Session.swift UI/SaveTemplateWindow.swift UI/ProjectRenameAlert.swift UI/ShellBars.swift UI/ProjectsView.swift \
         UI/RootView.swift Tests/ProjectTemplateSelfTest.swift Tests/SelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

{ echo "import Foundation"; awk '/^enum ProjectTemplateSelfTest/,/^}/' "$app/Tests/ProjectTemplateSelfTest.swift"; } > "$work/test.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ProjectTemplateSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("project templates: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
// CPU: Save as Template cuts the song down once per save; time it on 200 tracks of 50 clips.
var p = ProjectTemplateSelfTest.sampleSong()
let one = p.tracks[0]
p.tracks = (0..<200).map { i in var t = one; t.name = "T\(i)"; t.regions = Array(repeating: one.regions[0], count: 50); return t }
let start = Date()
var kept = 0
for _ in 0..<20 { kept += ProjectTemplateRule.strip(p, TemplateOptions(includeClips: true), defaultInstrument: ProjectTemplateSelfTest.ms26).tracks.count }
let per = Date().timeIntervalSince(start) / 20
print(String(format: "template strip: %.2f ms for 200 tracks × 50 clips (%d kept)", per * 1_000, kept))
if per > 0.05 { print("  FAIL cutting a song down for a template is too slow"); exit(1) }
SWIFT
"$swiftc" -O "$here/stubs.swift" "$app/Model/ProjectRename.swift" "$app/Model/ProjectTemplates.swift" "$work/test.swift" "$work/main.swift" -o "$work/templates"
"$work/templates"

rule() { if ! grep -qF -- "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/ShellBars.swift 'Button("Save As…") { session.savingProjectAs = true }' "the project name's menu must hold Save As…"
rule UI/ShellBars.swift 'Button("Save as Template…") { session.templateWindowOpen = true }' "the project name's menu must hold Save as Template…"
rule UI/ShellBars.swift 'TemplateMenu()' "the project name's menu must hold Templates"
rule UI/RootView.swift 'SaveTemplateWindow(isPresented: $session.templateWindowOpen)' "the Save as Template window must be shown at the root"
rule UI/RootView.swift '.modifier(SaveProjectAsAlert())' "the Save As prompt must be attached at the root"
rule UI/RootView.swift '.modifier(DeleteTemplateAlert())' "deleting a template must ask first"
rule UI/ProjectRenameAlert.swift 'session.saveProjectAs($0)' "Save As must go through the copy's name rule"
rule Model/Session+Templates.swift 'history.patchAll' "undo after Save As must stay on the copy"
rule Model/Session+Templates.swift 'store.usesAppDefaults ? templates.defaultName : nil' "only the app's own store starts songs from the default template"
rule Model/Session+Templates.swift 'ProjectRename.firstFree(takenStems: store.projectStems())' "a new song must take a free name"
rule UI/ProjectsView.swift '.focused($nameFieldFocused)' "New Tape's card must type its name at once"
rule UI/ProjectsView.swift 'Text(nameProblem ?? "Name your new tape")' "New Tape must show its prompt above the tape"
rule UI/ProjectsView.swift 'namingURL = url' "New Tape must start naming the tape it made"
if grep -q 'session.renameProject(n == 1' "$app/UI/ProjectsView.swift"; then echo "  FAIL New Tape must not name the song with an undo step"; fail=1; fi
if [ $fail -ne 0 ]; then exit 1; fi
echo "project templates checks: OK"
