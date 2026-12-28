#!/usr/bin/env bash
# Isolated, synthetic boundary reproductions. No user songs, networking, or app writes.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
app="$root/DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
ulimit -c 0 || true
swiftc=$(command -v swiftc)
fail=0

# Compile the actual ProjectStore methods in a small Foundation fixture, with
# unrelated model/plugin migration and version backup I/O stood in.
cat > "$work/Store.swift" <<'SWIFT'
import Foundation
struct Project: Codable { var id = UUID(); var name: String; var payload: String }
final class ProjectStore {
    let documents: URL
    static let encoder = JSONEncoder()
    private(set) var attemptedBackups: [(URL, UUID)] = []
    init(root: URL) { documents = root }
    func load(_ url: URL) throws -> Project { try JSONDecoder().decode(Project.self, from: Data(contentsOf: url)) }
    func backUp(_ existing: URL, id: UUID) { attemptedBackups.append((existing, id)) }
}
SWIFT
{
    echo 'extension ProjectStore {'
    awk '/^    func url\(for project: Project\)/,/^    }/' "$app/Model/ProjectStore.swift"
    awk '/^    func url\(forName name: String\)/,/^    }/' "$app/Model/ProjectStore.swift"
    awk '/^    func save\(_ project: Project\)/,/^    }/' "$app/Model/ProjectStore.swift"
    awk '/^    func rename\(_ url: URL, to name: String\)/,/^    }/' "$app/Model/ProjectStore.swift"
    awk '/^    func moveProjectFile\(_ url: URL, toName name: String\)/,/^    }/' "$app/Model/ProjectStore.swift"
    awk '/^    private func write<T: Encodable>/,/^    }/' "$app/Model/ProjectStore.swift"
    echo '}'
} >> "$work/Store.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let fm = FileManager.default
let folder = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-AUDIT-" + UUID().uuidString, isDirectory: true)
try fm.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: folder) }
let store = ProjectStore(root: folder)
var reproduced = 0
for (label, name) in [("backslash", "Track\\Name"), ("embedded control", "Track\nName"),
                      ("80 emoji", String(repeating: "🌟", count: 80))] {
    let stem = ProjectRename.fileStem(name)
    let accepted = ProjectRename.problem(name, current: "Source", takenStems: ["Source"]) == nil
    let destinationAccepted = InputPath.leaf(stem + ".dawbreaker")
    if accepted && !destinationAccepted {
        reproduced += 1
        print("REPRO NAME: \(label) accepted by UI validation, refused by file boundary")
    } else { print("SAFE OR HANDLED NAME: \(label) ui=\(accepted) destination=\(destinationAccepted)") }
}
var source = Project(name: "Source", payload: "SOURCE")
try store.save(source)
let old = store.url(for: source)
let invalid = "Track\\Name"
let moved = store.moveProjectFile(old, toName: invalid)
source.name = invalid
do {
    try store.save(source)
    print("NAME MOVE/SAVE: save returned successfully")
} catch {
    let oldExists = fm.fileExists(atPath: old.path)
    let movedExists = fm.fileExists(atPath: moved.path)
    if !oldExists || movedExists {
        reproduced += 1
        print("REPRO RENAME: invalid destination move changed disk before failing save; originalExists=\(oldExists) movedExists=\(movedExists)")
    } else { print("NAME MOVE/SAVE: refusal left original in place") }
}
// Actual ProjectStore.rename delegates to a move that returns the occupied
// destination, then still calls save. Backups here only record the requested id.
let a = Project(name: "A", payload: "FIRST")
let b = Project(name: "B", payload: "SECOND")
try store.save(a); try store.save(b)
let aURL = store.url(for: a), bURL = store.url(for: b)
let originalB = try Data(contentsOf: bURL)
do {
    _ = try store.rename(aURL, to: b.name)
    print("COLLISION STORE RENAME: returned successfully")
} catch {
    print("COLLISION STORE RENAME: threw \(type(of: error))")
}
let afterB = try? Data(contentsOf: bURL)
let targetedWrongOwner = store.attemptedBackups.contains { $0.0 == bURL && $0.1 == a.id }
if afterB != originalB || targetedWrongOwner {
    reproduced += 1
    print("REPRO OCCUPIED RENAME: target changed/missing=\(afterB != originalB), save attempted against B under A identity=\(targetedWrongOwner)")
} else { print("SAFE OCCUPIED RENAME: target untouched and no foreign save attempted") }
print("NAME/STORE REPRODUCTIONS: \(reproduced)")
if reproduced > 0 { exit(3) }
SWIFT
"$swiftc" "$app/Model/InputPath.swift" "$app/Model/ProjectRename.swift" "$app/Model/ImportLimits.swift" "$work/Store.swift" "$work/main.swift" -o "$work/project-store"
set +e
"$work/project-store"
rc=$?
set -e
if [ "$rc" = 3 ]; then fail=1; elif [ "$rc" != 0 ]; then echo "HARNESS FAILED: store probe exit $rc"; exit 2; fi

# Replay the exact SongEnd functions used during Project.decode, in separate
# processes so one integer overflow cannot interrupt the rest of the audit.
cat > "$work/main.swift" <<'SWIFT'
import Foundation
switch CommandLine.arguments[1] {
case "bars":
    print(SongEnd.beats(bars: 128, beatsPerBar: Int.max))
case "grow":
    print(SongEnd.grown(bars: 128, toCover: 1e30, beatsPerBar: 4))
default: fatalError("unknown probe")
}
SWIFT
"$swiftc" "$app/Model/SongEnd.swift" "$work/main.swift" -o "$work/project-boundary"
for kind in bars grow; do
    set +e
    "$work/project-boundary" "$kind" > "$work/$kind.log" 2>&1
    rc=$?
    set -e
    if [ "$rc" = 0 ]; then
        echo "BOUNDARY $kind handled: $(cat "$work/$kind.log")"
    elif grep -Eqi 'overflow|not representable|cannot be converted|illegal instruction|swift runtime failure|signal 4' "$work/$kind.log"; then
        grep -Eim1 'overflow|not representable|cannot be converted|swift runtime failure|signal 4' "$work/$kind.log" || true
        echo "REPRO PROJECT NUMERIC TRAP: $kind (isolated exit $rc)"
        fail=1
    else
        echo "HARNESS FAILED: $kind exit $rc"
        tail -10 "$work/$kind.log"
        exit 2
    fi
done

# The existing security test's Foundation fixture can exercise the actual
# importProject body. Add only the clip identity fields needed for this probe.
python3 - "$root/tools/inputsecurity/store-fixture.swift" "$work/ImportStore.swift" <<'PY'
import pathlib, sys
s = pathlib.Path(sys.argv[1]).read_text()
old = "struct AudioClip: Codable { var fileName: String;"
assert old in s
s = s.replace(old, "struct AudioClip: Codable { var id = UUID(); var detectedTempo: Double? = nil; var fileName: String;", 1)
pathlib.Path(sys.argv[2]).write_text(s)
PY
{
    awk '/^    func importProject\(from picked: URL\) throws -> URL \{/,/^    }/' "$app/Model/ProjectStore.swift"
    awk '/^    private func importPackageAudio\(/,/^    }/' "$app/Model/ProjectStore.swift"
    echo '}'
} >> "$work/ImportStore.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let fm = FileManager.default
let folder = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-IMPORT-AUDIT-" + UUID().uuidString, isDirectory: true)
try fm.createDirectory(at: folder, withIntermediateDirectories: true)
defer { try? fm.removeItem(at: folder) }
let store = try ProjectStore(folder.appendingPathComponent("Local", isDirectory: true))
let source = folder.appendingPathComponent("Synthetic.dawbreaker")
let original = AudioClip(detectedTempo: 120, fileName: "Offline.wav")
var duplicate = original
duplicate.detectedTempo = 121
let fixture = Project(name: "Synthetic", audioClips: [original, duplicate])
try JSONEncoder().encode(fixture).write(to: source)
do {
    let target = try store.importProject(from: source)
    let saved = try store.load(target)
    let ids = saved.audioClips.map(\.id)
    if Set(ids).count != ids.count {
        print("REPRO IMPORT DUPLICATE AUDIO IDENTITIES: imported \(ids.count) entries with \(Set(ids).count) unique IDs.")
        exit(3)
    }
    print("SAFE DUPLICATE AUDIO IDENTITIES: imported with unique IDs.")
} catch {
    print("SAFE DUPLICATE AUDIO IDENTITIES: import rejected.")
}
SWIFT
"$swiftc" "$app/Model/InputPath.swift" "$app/Model/ProjectPackage.swift" "$app/Model/ProjectRename.swift" "$app/Model/ImportLimits.swift" "$work/ImportStore.swift" "$work/main.swift" -o "$work/import-duplicate"
set +e
"$work/import-duplicate"
rc=$?
set -e
if [ "$rc" = 3 ]; then fail=1; elif [ "$rc" != 0 ]; then echo "HARNESS FAILED: import probe exit $rc"; exit 2; fi
# Exercise the exact duplicate-key expression used by Tempo Sync from Audio,
# without calling an iOS-only detector or instantiating an audio engine.
{
    cat <<'SWIFT'
import Foundation
struct Clip { var id: UUID; var detectedTempo: Double? }
let id = UUID()
let clips = [Clip(id: id, detectedTempo: 120), Clip(id: id, detectedTempo: 121)]
struct Project { var audioClips: [Clip] }
let p = Project(audioClips: clips)
SWIFT
    awk '/let tempos = Dictionary\(uniqueKeysWithValues: p.audioClips.compactMap/{started=1} started {print; if (++n == 3) exit}' "$app/Model/FlexTimeEdits.swift"
    echo 'print(tempos.count)'
} > "$work/main.swift"
"$swiftc" "$work/main.swift" -o "$work/tempo-duplicate"
set +e
"$work/tempo-duplicate" > "$work/tempo.log" 2>&1
rc=$?
set -e
if [ "$rc" != 0 ] && grep -Eqi 'duplicate values|duplicate key|swift runtime failure' "$work/tempo.log"; then
    grep -Eim1 'duplicate values|duplicate key|swift runtime failure' "$work/tempo.log" || true
    echo "REPRO TEMPO SYNC DUPLICATE-KEY TRAP: isolated exit $rc"
    fail=1
elif [ "$rc" != 0 ]; then
    echo "HARNESS FAILED: tempo dictionary exit $rc"; tail -10 "$work/tempo.log"; exit 2
else
    echo "SAFE TEMPO DICTIONARY: $(cat "$work/tempo.log") keys"
fi
echo "Boundary repro audit exit=$fail (1 means actual defect reproduced; 2 means harness issue)."
exit "$fail"
