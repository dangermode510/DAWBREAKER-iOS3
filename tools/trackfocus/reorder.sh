#!/bin/sh
# Compile the production drag geometry and project/session move implementation.
# Lightweight Track/Session fixtures stand in for Apple audio/UI dependencies;
# stack normalization and the header multi-selection resolution are actual source.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/fixtures.swift" <<'SWIFT'
import Foundation
enum Kind { case midi, bus }
struct Track: Equatable {
    var id = UUID()
    var stackParentID: UUID? = nil
    var kind: Kind = .midi
    var stackKind: StackKind? = nil
    var stackCollapsed = false
    var sequencer: Int? = nil
    var laneHeight: Double = 50
    var payload = UUID()
    var isStackMain: Bool { stackKind != nil && kind == .bus }
}
enum StackKind { case summing, folder }
struct Project: Equatable {
    var tracks: [Track]
    func track(_ id: UUID) -> Track? { tracks.first { $0.id == id } }
    var mixerTracks: [Track] { arrangeTracks }
    mutating func normalizeOutputs() {}
}
final class Session {
    var project: Project
    var selectedTrackIDs: Set<UUID> = []
    var selectedChannelID: UUID? = nil
    var selectedTrackList: [UUID] { project.tracks.filter { selectedTrackIDs.contains($0.id) }.map(\.id) }
    var automationView = false
    var history: [Project] = []
    var labels: [String] = []
    var flashes: [String] = []
    init(_ p: Project) { project = p }
    func edit(_ label: String, _ change: (inout Project) -> Void) {
        history.append(project); labels.append(label); change(&project)
    }
    func flash(_ s: String) { flashes.append(s) }
    func drawnArrangeTracks() -> [Track] { project.arrangeTracks }
    func undo() { if let previous = history.popLast() { project = previous } }
}
SWIFT
{
    echo 'import Foundation'
    echo 'extension Project {'
    awk '/^    func stackAncestorIDs/{p=1} /^    \/\/\/ The tracks. part/{p=0} p' "$app/Model/TrackStacks.swift"
    echo '}'
    echo 'extension Session {'
    awk '/^    func menuTracks\(/{p=1} p{print} p && /^    }/{exit}' "$app/Model/TrackSelection.swift"
    echo '}'
} > "$work/stack.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var checks = 0
func check(_ ok: @autoclosure () -> Bool, _ reason: String) {
    checks += 1
    if !ok() { fatalError(reason) }
}
func rows(_ tracks: [Track]) -> [TrackReorderPlan.Row] {
    tracks.map { .init(id: $0.id, parent: $0.stackParentID, length: $0.laneHeight) }
}
let a = Track(), b = Track(), c = Track(), d = Track(), e = Track()
let flat = [a,b,c,d,e]
let ids = flat.map(\.id)
let rr = rows(flat)
let plan = TrackReorderPlan(rows: rr, moving: b.id, selection: [b.id,c.id])!
check(plan.movingHeads == [b.id,c.id] && plan.movingRows == [b.id,c.id], "selection order")
check(plan.before(-1000) == a.id && plan.before(1000) == nil, "both extremes")
check(plan.isNoMove(0) && plan.isNoMove(10), "no move at rest")
check(plan.offsets(50)[b.id] == 50 && plan.offsets(50)[c.id] == 50 && plan.offsets(50)[d.id] == -100, "block follows the pointer")
let noncontiguous = TrackReorderPlan(rows: rr, moving: d.id, selection: [d.id,b.id])!
check(noncontiguous.movingHeads == [b.id,d.id], "noncontiguous order")
check(noncontiguous.offsets(0)[d.id] == 0 && noncontiguous.isNoMove(0), "grabbed row stays under pointer")
check(TrackReorderPlan(rows: rr, moving: a.id, selection: [b.id,c.id]) == nil, "unselected grip not admitted")
check(TrackReorderPlan(rows: rr, moving: b.id, selection: [b.id,UUID()]) == nil, "unknown selected row")
let single = TrackReorderPlan(rows: rr, moving: b.id)!
check(single.before(60) == d.id && single.offsets(60)[c.id] == -50, "single drag unchanged")
check(RackUnitReorder.plan(ids: ids, widths: [50,70,80,90,100], moving: 0)?.before(10000) == nil, "rack unchanged")

// Exercise every subset, every grabbed member, every drop gap, unequal row heights.
let varied = (0..<7).map { i -> Track in var t = Track(); t.laneHeight = Double(15 + 17*i); return t }
let source = Project(tracks: varied)
let sourceIDs = varied.map(\.id)
for mask in 1..<(1 << varied.count) {
    let selected = varied.enumerated().filter { mask & (1 << $0.offset) != 0 }.map(\.element)
    if selected.count < 2 { continue }
    let picked = selected.map(\.id)
    let remaining = varied.filter { !picked.contains($0.id) }
    for anchor in selected {
        let plan = TrackReorderPlan(rows: rows(varied), moving: anchor.id, selection: Array(picked.reversed()))!
        let anchorStart = varied.prefix { $0.id != anchor.id }.reduce(0.0) { $0 + $1.laneHeight }
        let anchorOffset = selected.prefix { $0.id != anchor.id }.reduce(0.0) { $0 + $1.laneHeight }
        for gap in 0...remaining.count {
            let targetLeading = remaining.prefix(gap).reduce(0.0) { $0 + $1.laneHeight }
            let delta = targetLeading + anchorOffset - anchorStart
            check(plan.targetIndex(delta) == gap, "exact insertion gap")
            let expected = Array(remaining.prefix(gap)) + selected + Array(remaining.dropFirst(gap))
            let offsets = plan.offsets(delta)
            var origin: [UUID:Double] = [:], pos = 0.0
            for t in varied { origin[t.id] = pos; pos += t.laneHeight }
            pos = 0
            for t in expected {
                check(abs(origin[t.id]! + (offsets[t.id] ?? 0) - pos) < 1e-9, "painted positions match drop")
                pos += t.laneHeight
            }
            var model = source
            let changed = model.moveTracks(picked, before: plan.before(delta))
            check(model.tracks == expected, "actual order and payload parity")
            check(changed == (expected.map(\.id) != sourceIDs), "exact no-op decision")
        }
    }
}
var stack = Track(); stack.kind = .bus; stack.stackKind = .summing
var child = Track(); child.stackParentID = stack.id
var nested = Track(); nested.kind = .bus; nested.stackKind = .folder; nested.stackParentID = stack.id
var grandchild = Track(); grandchild.stackParentID = nested.id
let tree = Project(tracks: [a,stack,child,nested,grandchild,b,c])
var p = tree
check(p.reorderHeads([stack.id,child.id,grandchild.id,b.id]) == [stack.id,b.id], "no duplicated descendants")
let st = TrackReorderPlan(rows: rows(tree.tracks), moving: stack.id, selection: [stack.id,b.id])!
check(st.movingRows == [stack.id,child.id,nested.id,grandchild.id,b.id], "visible subtree follows")
check(p.moveTracks([stack.id,b.id], before: nil), "stack group moves")
check(p.tracks == [a,c,stack,child,nested,grandchild,b], "nested subtree remains intact")
var invalid = tree
check(!invalid.moveTracks([child.id,b.id], before: a.id) && invalid == tree, "mixed parent rejected without changes")
check(!invalid.moveTracks([a.id,b.id], before: child.id) && invalid == tree, "no reparent")
check(!invalid.moveTracks([a.id,b.id], before: a.id) && invalid == tree, "self target rejected")
check(!invalid.moveTracks([a.id,b.id], before: UUID()) && invalid == tree, "stale target rejected")
var closed = stack; closed.stackCollapsed = true
let closedTree = Project(tracks:[a,closed,child,nested,grandchild,b,c])
let closedPlan = TrackReorderPlan(rows: rows(closedTree.arrangeTracks), moving: closed.id, selection: [closed.id,b.id])!
check(closedPlan.movingRows == [closed.id,b.id], "collapsed hidden rows do not draw")
var closedMove = closedTree
check(closedMove.moveTracks(closedPlan.movingHeads, before: nil) && closedMove.tracks == [a,c,closed,child,nested,grandchild,b], "hidden rows travel too")
let session = Session(Project(tracks: flat))
session.selectedTrackIDs = [b.id,c.id]; session.selectedChannelID = c.id
let sp = session.trackReorderPlan(rows: rr, pressed: b.id)!
check(!sp.allowsTrackCopy && sp.movingHeads == [b.id,c.id], "multi-selection receives group move")
session.moveTracks(sp.movingHeads, before: nil)
check(session.project.tracks == [a,d,e,b,c] && session.history.count == 1, "one edit")
check(session.selectedTrackIDs == [b.id,c.id] && session.selectedChannelID == c.id, "selection preserved")
session.undo()
check(session.project.tracks == flat, "undo exact")
let unselected = session.trackReorderPlan(rows: rr, pressed: a.id)!
check(unselected.allowsTrackCopy && unselected.movingHeads == [a.id], "unselected and copy behavior unchanged")
let mixed = Session(tree); mixed.selectedTrackIDs = [child.id,b.id]
check(mixed.trackReorderPlan(rows: rows(tree.tracks), pressed: child.id) == nil && mixed.flashes.count == 1, "mixed-parent drag refused before lift")
print("Track reorder: \(checks) checks passed")
SWIFT
swiftc -O "$work/fixtures.swift" "$work/stack.swift" "$app/Model/TrackReorder.swift" "$work/main.swift" -o "$work/reorder"
"$work/reorder"
swiftc -frontend -parse "$app/UI/TrackReorderGesture.swift"
grep -Fq 'session.trackReorderPlan(rows: rows(), pressed: trackID)' "$app/UI/TrackReorderGesture.swift"
grep -Fq 'session.moveTracks(r.movingHeads, before: r.before)' "$app/UI/TrackReorderGesture.swift"
