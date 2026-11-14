#!/bin/sh
# Rename… (the project name's menu, both themes; the Projects page's tapes) on Linux (no Xcode):
#  1. the Swift files this touches parse;
#  2. the name rule (Model/ProjectRename.swift) and the file move (ProjectStore.moveProjectFile,
#     lifted with url(forName:) and projectStems()) run Tests/ProjectRenameSelfTest.swift, then
#     the rule is timed;
#  3. the sources keep the menu item, the prompt and the undo / file link whole.
# Renaming the open song with real plug-ins (title, file, undo / redo) is R PROJECT RENAME on the iPad.
# Usage: tools/projectrename/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
fail=0

for f in Model/ProjectRename.swift Model/ProjectStore.swift Model/Session+Files.swift Model/Session.swift \
         UI/ProjectRenameAlert.swift UI/ShellBars.swift UI/ProjectsView.swift UI/RootView.swift Tests/ProjectRenameSelfTest.swift; do
  if ! "$swiftc" -parse "$app/$f" > "$work/parse.log" 2>&1; then echo "  FAIL $f does not parse"; head -20 "$work/parse.log"; fail=1; fi
done

{
  echo "import Foundation"
  cat "$app/Model/ProjectRename.swift"
  echo "final class ProjectStore {"
  echo "    let documents: URL"
  echo "    init(root: URL) { documents = root }"
  echo "    func listProjects() -> [URL] { ((try? FileManager.default.contentsOfDirectory(at: documents, includingPropertiesForKeys: nil)) ?? []).filter { \$0.pathExtension == \"dawbreaker\" } }"
  awk '/    func url\(forName name: String\) -> URL \{/,/^    }/' "$app/Model/ProjectStore.swift"
  awk '/    func projectStems\(\) -> \[String\] \{/,/^    }/' "$app/Model/ProjectStore.swift"
  awk '/    @discardableResult/{held=$0; next} /    func moveProjectFile/{print held; on=1} on{print} on&&/^    }/{on=0} {held=""}' "$app/Model/ProjectStore.swift"
  echo "}"
  awk '/^enum ProjectRenameSelfTest/,/^}/' "$app/Tests/ProjectRenameSelfTest.swift"
} > "$work/rename.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
ProjectRenameSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("project rename: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
// CPU: the rule runs once per Rename tap against every saved project; time it against 2,000.
let stems = (0..<2_000).map { "Song \($0)" }
let start = Date()
var refused = 0
for i in 0..<1_000 { if ProjectRename.problem("Song \(i)", current: "Song 1", takenStems: stems) != nil { refused += 1 } }
let per = Date().timeIntervalSince(start) / 1_000
print(String(format: "rename rule: %.3f ms per Rename tap with 2,000 projects (%d refused)", per * 1_000, refused))
if per > 0.05 { print("  FAIL the rename rule is too slow for a tap"); exit(1) }
SWIFT
"$swiftc" -O "$work/rename.swift" "$work/main.swift" -o "$work/rename"
"$work/rename"

rule() { if ! grep -qF "$2" "$app/$1"; then echo "  FAIL $3"; fail=1; fi; }
rule UI/ShellBars.swift 'Button("Rename…") { session.renamingProject = true }' "the project name's menu must hold Rename…"
rule UI/RootView.swift '.modifier(RenameProjectAlert())' "the Rename… prompt must be attached at the root"
rule UI/ProjectRenameAlert.swift 'session.renameOpenProject(to: $0)' "Rename… must go through the name rule"
rule UI/ProjectsView.swift 'session.renameOpenProject(to: typed)' "renaming the open tape on the Projects page must be the same rename"
rule UI/ProjectsView.swift 'ProjectRename.problem(name, current: t.name' "renaming another tape must refuse empty and taken names"
rule Model/Session.swift 'fileFollowsName(from: name)' "undo / redo of Rename… must move the file too"
rule Model/Session+Files.swift 'ProjectRename.problem(name, current: project.name' "Rename… must refuse empty and taken names"
rule Model/ProjectStore.swift 'ProjectRename.fileStem(name)' "the save file must use the rename rule's file name"
if grep -q 'Button("Rename…")' "$app/UI/ShellBars.swift" && \
   [ "$(grep -n 'Button("Save")' "$app/UI/ShellBars.swift" | head -1 | cut -d: -f1)" -gt "$(grep -n 'Button("Rename…")' "$app/UI/ShellBars.swift" | head -1 | cut -d: -f1)" ]; then
  echo "  FAIL Rename… must come right after Save"; fail=1
fi
if [ $fail -ne 0 ]; then exit 1; fi
echo "project rename checks: OK"
