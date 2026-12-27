import Foundation

var failures = 0, checks = 0
func check(_ ok: Bool, _ message: String) {
    checks += 1
    if !ok { failures += 1; print("FAIL: " + message) }
}

let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("daw-search-\(UUID().uuidString)", isDirectory: true)
defer { try? fm.removeItem(at: root) }
try fm.createDirectory(at: root, withIntermediateDirectories: true)
let nested = root.appendingPathComponent("pack/sub", isDirectory: true)
try fm.createDirectory(at: nested, withIntermediateDirectories: true)
// Address the old 20k/40k hard limit with a real metadata walk. Empty audio-named fixtures
// exercise the index only; no audio is produced, read, played or decoded.
for i in 0..<40_005 {
    let u = nested.appendingPathComponent("name_\(i).wav")
    if !fm.createFile(atPath: u.path, contents: Data()) { fatalError("fixture creation failed") }
}
let midi = nested.appendingPathComponent("deep_idea.mid")
_ = fm.createFile(atPath: midi.path, contents: Data())
let hidden = nested.appendingPathComponent(".private.wav")
_ = fm.createFile(atPath: hidden.path, contents: Data())
let symlink = root.appendingPathComponent("link")
try fm.createSymbolicLink(at: symlink, withDestinationURL: nested)
var discovered = Set<String>(), folders = Set<String>()
LibrarySearchFiles.walk(root, cancelled: { false }) { url, directory in
    let relative = LibrarySearchFiles.relative(url, to: root)
    if directory { folders.insert(relative) } else { discovered.insert(relative) }
}
check(discovered.count == 40_006, "search visits every supported-name fixture beyond both old caps; got \(discovered.count)")
check(discovered.contains("pack/sub/name_40004.wav") && discovered.contains("pack/sub/deep_idea.mid"), "deep files and MIDI are reached")
check(folders == ["pack", "pack/sub"], "nested folders are indexed; symlinks are not followed")
check(!discovered.contains("pack/sub/.private.wav") && !discovered.contains("link"), "hidden files and symlinks are excluded")
var visits = 0
LibrarySearchFiles.walk(root, cancelled: { visits >= 11 }) { _, _ in visits += 1 }
check(visits == 11, "cancel stops metadata traversal promptly")
var cancelledVisits = 0
LibrarySearchFiles.walk(root, cancelled: { true }) { _, _ in cancelledVisits += 1 }
check(cancelledVisits == 0, "pre-cancelled scan never visits anything")
let siblings = root.deletingLastPathComponent().appendingPathComponent(root.lastPathComponent + "x/other.mid")
check(LibrarySearchFiles.relative(siblings, to: root) == "other.mid", "similar-looking sibling is not incorrectly treated as a child")
let terms = LibrarySearchRank.terms("808-KICK.wav")
check(LibrarySearchRank.score(title: "808 kick", keywords: "wav", terms: terms) != nil, "all filename words including format match")
check(LibrarySearchRank.score(title: "808 kick", keywords: "wav", terms: ["snare"]) == nil, "unrelated results do not match")
print("R LIBRARY GLOBAL SEARCH: \(checks - failures)/\(checks) passed")
if failures != 0 { exit(1) }
