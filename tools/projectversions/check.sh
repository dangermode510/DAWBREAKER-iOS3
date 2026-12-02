#!/bin/sh
# Project versions and backups on Linux (no Xcode): compiles the real Model/ProjectVersions.swift
# against a stand-in store (a temporary folder) and runs R PROJECT VERSIONS: file names hold the
# time, kind and name and read back; each Save keeps the file it replaces as a backup, never twice
# the same, at most ten (the oldest go, named versions never); Save Version… keeps the song under
# a name; the list is newest first. Then checks the wiring: the store backs up before it writes a
# song, deleting a song deletes its versions, the project menu has Save Version… and Versions…,
# and opening a version reloads every plug-in from it.
# Usage: tools/projectversions/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/stubs.swift" <<'SWIFT'
import Foundation
struct Project: Codable, Equatable { var id = UUID(); var name = "Song"; var note = "" }
final class ProjectStore {
    let documents: URL
    init(root: URL) { documents = root }
    func load(_ url: URL) throws -> Project { try JSONDecoder().decode(Project.self, from: Data(contentsOf: url)) }
    func writeProject(_ project: Project, to url: URL) throws { try JSONEncoder().encode(project).write(to: url, options: .atomic) }
}
SWIFT
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var failures = 0
func check(_ ok: Bool, _ what: String) { print((ok ? "ok   " : "FAIL ") + "R PROJECT VERSIONS: " + what); if !ok { failures += 1 } }

let t0 = Date(timeIntervalSince1970: 1_800_000_000)
let name = ProjectVersions.fileName(date: t0, name: "Before / vocals_v2", backup: false)
let back = ProjectVersions.parse(name)
check(back?.date == t0 && back?.name == "Before vocals v2" && back?.backup == false,
      "a version's file name holds its time, kind and name, made safe (\(name))")
check(ProjectVersions.parse("Song.dawbreaker") == nil && ProjectVersions.parse("x_B_y.txt") == nil, "other files are not versions")
check(ProjectVersions.cleanName("   ") == "Version", "an empty name is Version")

let root = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent("pv-\(UUID().uuidString)")
try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
defer { try? FileManager.default.removeItem(at: root) }
let store = ProjectStore(root: root)
var song = Project()
let file = root.appendingPathComponent("Song.dawbreaker")

store.backUp(file, id: song.id, now: t0)
check(store.listVersions(of: song.id).isEmpty, "the first save has nothing to back up")

for i in 0..<13 {
    song.note = "take \(i)"
    try! store.writeProject(song, to: file)
    store.backUp(file, id: song.id, now: t0.addingTimeInterval(Double(i) * 60))
}
var list = store.listVersions(of: song.id)
check(list.count == ProjectVersions.keepBackups && list.allSatisfy(\.isBackup), "ten backups kept (\(list.count))")
check(list.first.flatMap { try? store.loadVersion($0) }?.note == "take 12" && list.last.flatMap { try? store.loadVersion($0) }?.note == "take 3",
      "newest first; the oldest beyond ten are gone")

store.backUp(file, id: song.id, now: t0.addingTimeInterval(60 * 20))
check(store.listVersions(of: song.id).count == list.count, "saving again with nothing changed adds no second copy")

song.note = "mixed"
let v = try! store.saveVersion(song, name: "Mix A", now: t0.addingTimeInterval(-3_600))
check(v.name == "Mix A" && !v.isBackup && (try? store.loadVersion(v))?.note == "mixed", "Save Version keeps the song under its name")
for i in 13..<30 {
    song.note = "take \(i)"
    try! store.writeProject(song, to: file)
    store.backUp(file, id: song.id, now: t0.addingTimeInterval(Double(i) * 60))
}
list = store.listVersions(of: song.id)
check(list.contains(v) && list.filter(\.isBackup).count == 10, "a named version is never pruned, however old")
let same = try! store.saveVersion(song, name: "Mix A", now: t0.addingTimeInterval(-3_600))
check(same.url != v.url && store.listVersions(of: song.id).filter { !$0.isBackup }.count == 2, "two versions in the same second are two files")
store.deleteVersion(v)
check(!store.listVersions(of: song.id).contains(v), "Delete removes a version")
check(store.listVersions(of: UUID()).isEmpty, "another song has its own versions")

// A damaged song file: its newest readable backup, found by the song's name.
var other = Project(); other.name = "Other"; other.note = "other's"
let otherFile = root.appendingPathComponent("Other.dawbreaker")
try! store.writeProject(other, to: otherFile)
store.backUp(otherFile, id: other.id, now: t0.addingTimeInterval(99_999))
let newest = store.listVersions(of: song.id).first!
try! Data("{ not a song".utf8).write(to: newest.url)          // the newest backup is damaged too
let found = store.newestReadableCopy(named: "song")
check(found?.project.note == "take 28" && found?.project.id == song.id,
      "a damaged song opens its newest backup that reads, by name, skipping a damaged backup (\(found?.project.note ?? "none"))")
check(store.newestReadableCopy(named: "Other")?.project.note == "other's", "another song's backup is found by its own name")
check(store.newestReadableCopy(named: "Nothing Here") == nil, "no backup by that name: nothing")

print(failures == 0 ? "projectversions: all checks passed" : "projectversions: \(failures) FAILED")
exit(failures == 0 ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 -module-name VersionsCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
  "$app/Model/ProjectVersions.swift" 2>&1 | grep -v warning: | grep -B1 -A3 error: && exit 1
"$work/check"

fail=0
rule() { if grep -qF -- "$2" "$app/$1"; then echo "ok   $3"; else echo "FAIL $3 ($1)"; fail=1; fi; }
rule Model/ProjectStore.swift 'backUp(target, id: project.id)' "a save keeps the file it replaces"
rule Model/ProjectStore.swift 'removeItem(at: versionsFolder(for: id))' "deleting a song deletes its versions"
rule UI/ShellBars.swift 'Button("Save Version…") { session.savingVersion = true }' "the project menu has Save Version…"
rule UI/ShellBars.swift 'session.versionsWindowOpen = true' "the project menu has Versions…"
rule UI/RootView.swift 'ProjectVersionsWindow(isPresented: $session.versionsWindowOpen)' "Versions… opens its window"
rule UI/RootView.swift '.modifier(SaveVersionAlert())' "Save Version… asks for a name"
rule Model/Session+ProjectVersions.swift 'engine.forgetHeldPluginStates()' "opening a version reloads every plug-in from it"
rule Model/Session+Files.swift 'if let copy = store.newestReadableCopy(named: name) {' "a song file that can't be read opens its newest backup"
[ $fail = 0 ] && echo "projectversions: wiring passed" || exit 1
