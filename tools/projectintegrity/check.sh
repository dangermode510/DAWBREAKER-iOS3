#!/bin/bash
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
swiftc=${SWIFTC:-swiftc}
# Lift actual store functions, not parallel models of the file logic. Stand in for
# native audio types, security-scoped file APIs and the rest of the project.
{
  cat "$here/fixture.swift"
  grep 'private struct DiskIdentity:' "$app/Model/ProjectStore.swift"
  for method in 'func url(for project:' 'func url(forName name:' 'func projectStems()' 'func listProjects()' 'private static func diskIdentity(' 'private func recoverInterruptedRenames(' 'func allowRecoveredSave(' 'func save(_ project:' 'private static func samePhysicalFile(' 'static func sameTapeLocation(' 'func load(_ url:' 'private func checkDestination(' 'private func saveToFile(' 'func rename(' 'func writeAutosave(' 'func autosaveURL(' 'private func holdsNewerWork(' 'func loadLatest(' 'private func modified(' 'private func write<T:' 'private func writeData('; do
    awk -v method="$method" 'index($0, "    " method)==1 {show=1} show{print} show&&/^    }/ {show=0} show&&index($0, "    " method)==1&&/\{.*\}$/ {show=0}' "$app/Model/ProjectStore.swift"
  done
  echo '}'
  awk '/^struct MidiNote: Codable/,/^}/' "$app/Model/Regions.swift"
  awk '/^struct MidiControl: Codable/,/^}/' "$app/Model/MidiControls.swift"
  awk '/^enum ProjectIntegrity \{/,/^}/' "$app/Model/Project.swift"
} > "$work/Store.swift"
"$swiftc" -swift-version 5 "$app/Model/ProjectRename.swift" "$app/Model/ImportLimits.swift" "$app/Model/InputPath.swift" "$app/Model/SongEnd.swift" "$app/Model/MIDI2Voice.swift" "$app/Model/MIDI2Note.swift" "$work/Store.swift" "$here/main.swift" -o "$work/check"
"$work/check"
# Integration guards: an actual failing save must return before a deck switch or history move.
grep -q 'guard saveBeforeLeaving() else { return false }' "$app/Model/Session+Files.swift"
grep -q 'guard saveBeforeLeaving() else' "$app/Model/Session+Templates.swift"
grep -q 'guard session.saveBeforeLeaving() else' "$app/Model/Session+LiveLAN.swift"
grep -q 'guard save() else { return }' "$app/Model/Session+ProjectVersions.swift"
grep -q 'guard session.load(projectAt: url) else {' "$app/Model/ProjectsDeck.swift"
grep -q 'self.autosaveGeneration == generation' "$app/Model/Session+Files.swift"
grep -q 'if !saveRenamedHistoryState(p) { return false }' "$app/Model/Session.swift"
grep -q 'ProjectIntegrity.problem(tempo: tempo' "$app/Model/Project.swift"
echo 'project integrity entry-point guards passed'
# The manager can open despite a refused save, but never retires or replaces that draft.
# Only explicit studio Save offers the old Save As alert; Resume returns to protected work.
grep -q 'if offerCopyOnRefusal, error is ImportLimits.Refused { savingProjectAs = true }' "$app/Model/Session+Files.swift"
grep -q 'if !session.waitsForExport("OPENING PROJECTS") { showOpen = true }' "$app/UI/ShellBars.swift"
grep -q 'if !session.waitsForExport("OPENING PROJECTS") { showOpen = true }' "$app/UI/AltShell.swift"
grep -q 'case "Open Project": if !session.waitsForExport("OPENING PROJECTS") { showOpen = true }' "$app/UI/Shortcuts.swift"
grep -q 'Could not save the original:' "$app/UI/ProjectRenameAlert.swift"
grep -q 'if saveBeforeLeaving() { parkStudio() }' "$app/Model/Session+Files.swift"
grep -q 'guard !studioIsParked else { return true }' "$app/Model/Session+Files.swift"
grep -q 'session.enterProjectsManager()' "$app/UI/ProjectsView.swift"
grep -q 'Resume unsaved project' "$app/UI/ProjectsView.swift"
python3 - "$app" <<'GUARD'
from pathlib import Path
import sys
root = Path(sys.argv[1])
templates = (root / "Model/Session+Templates.swift").read_text()
body = templates.split("func createProject(_ plan: NewProjectPlan)", 1)[1].split("/// Save As", 1)[0]
assert body.index("try store.save(song)") < body.index("startSong(song)")
view = (root / "UI/ProjectsView.swift").read_text()
body = view.split("private func createTape(", 1)[1].split("private func delete(", 1)[0]
assert body.index("if let problem = session.createProject(plan) { return problem }") < body.index("isPresented = false")
assert "deck.tapePreview(url)" in view and "deck.openSong(url)" in view
print("save-before-open and backup recovery routes passed")
GUARD
echo 'interactive save recovery routes passed' 
grep -q 'if s.save(offerCopyOnRefusal: true) { s.flash("SAVED") }' "$app/UI/CommandPaletteView.swift"
