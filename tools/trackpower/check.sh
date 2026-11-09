#!/bin/sh
# Track On/Off on Linux (no Xcode), Model/TrackPower.swift:
#   rules  which tracks a power-light press acts on (a selection goes the pressed track's way),
#          a stack switched off switches off everything inside it (nested too), own switch only
#          lights the key;
#   CPU    what a switched-off track costs the audio thread per block (GraphSnapshot.renderFront:
#          buffers cleared once, then only its MIDI out reset; the mix loop skips it), single and
#          1,000 at once (first block included), percent of one core at 48 kHz, 256-frame blocks; against
#          the 2 % per-feature limit.
# Usage: tools/trackpower/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
# The model as the app has it: Track / Project cut down to the fields the rules read, with the
# app's own stackAncestorIDs, TrackPowerPlan and Project.trackIsOff / offTrackIDs.
{
  echo "import Foundation"
  echo "struct Track { var id = UUID(); var trackOff = false; var stackParentID: UUID? = nil }"
  echo "struct Project { var tracks: [Track] = [] }"
  echo "extension Project {"
  awk '/^    func stackAncestorIDs\(of id: UUID\)/,/^    }/' "$app/Model/TrackStacks.swift"
  echo "}"
  sed '1,2d' "$app/Model/TrackPower.swift"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ m: String) { if ok { passed += 1 } else { failed.append(m) } }

let a = UUID(), b = UUID(), c = UUID()
var plan = TrackPowerPlan.targets(pressed: a, group: [.init(id: a, off: false)])
check(plan.off && plan.ids == [a], "a press on a track that is on switches it off")
plan = TrackPowerPlan.targets(pressed: a, group: [.init(id: a, off: true)])
check(!plan.off && plan.ids == [a], "a press on a track that is off switches it on")
plan = TrackPowerPlan.targets(pressed: a, group: [.init(id: a, off: false), .init(id: b, off: true), .init(id: c, off: false)])
check(plan.off && plan.ids == [a, c], "a press in a selection switches the rest the pressed track's way")
plan = TrackPowerPlan.targets(pressed: b, group: [.init(id: a, off: false), .init(id: b, off: true), .init(id: c, off: true)])
check(!plan.off && plan.ids == [b, c], "a press on an off track in a selection switches the off ones on")
plan = TrackPowerPlan.targets(pressed: UUID(), group: [.init(id: a, off: false)])
check(plan.ids.isEmpty, "a press on a track not in the group does nothing")

// Stacks: main M holds S1 and inner main N, which holds S2.
var m = Track(), n = Track(), s1 = Track(), s2 = Track(), loose = Track()
n.stackParentID = m.id; s1.stackParentID = m.id; s2.stackParentID = n.id
var p = Project(tracks: [m, n, s1, s2, loose])
check(p.offTrackIDs.isEmpty && !p.trackIsOff(s2.id), "nothing off by default")
p.tracks[0].trackOff = true
check(p.trackIsOff(s1.id) && p.trackIsOff(s2.id) && p.trackIsOff(n.id) && !p.trackIsOff(loose.id), "a stack switched off switches off everything inside, nested too")
check(p.offTrackIDs == [m.id, n.id, s1.id, s2.id], "offTrackIDs lists the stack and everything inside")
p.tracks[0].trackOff = false; p.tracks[1].trackOff = true
check(p.trackIsOff(s2.id) && !p.trackIsOff(s1.id) && !p.trackIsOff(m.id), "an inner stack switched off leaves its outer stack on")
check(!p.trackIsOff(UUID()), "an unknown track is not off")

// CPU: a switched-off track's block as GraphSnapshot.renderFront runs it: the buffers are
// cleared once (whole capacity), then each block only resets its MIDI out and checks the flag;
// the mix loop skips it (no fader, sends or output).
final class OffNode {
    let left = UnsafeMutablePointer<Float>.allocate(capacity: 4096), right = UnsafeMutablePointer<Float>.allocate(capacity: 4096)
    var midiOutCount = 3, offSilenced = false
}
let frames = 256, sr = 48000.0
func time(_ tracks: Int, blocks: Int) -> Double {
    let nodes = (0..<tracks).map { _ in OffNode() }
    var sink = 0
    let t0 = DispatchTime.now().uptimeNanoseconds
    for _ in 0..<blocks {
        for n in nodes {
            n.midiOutCount = 0
            if !n.offSilenced { n.left.update(repeating: 0, count: 4096); n.right.update(repeating: 0, count: 4096); n.offSilenced = true }
            sink &+= n.midiOutCount
        }
    }
    let secs = Double(DispatchTime.now().uptimeNanoseconds - t0) / 1e9
    if sink != 0 { print("?") }
    return secs / (Double(blocks * frames) / sr) * 100
}
_ = time(10, blocks: 200)
let one = time(1, blocks: 20000)
let thousand = time(1000, blocks: 2000)
print(String(format: "trackpower CPU: one track switched off %.4f %% of a core, 1,000 switched off %.3f %%", one, thousand))
check(one < 2 && thousand < 2, "switched-off tracks must cost under 2 % of a core, even 1,000 of them")
print("trackpower: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/trackpower" 2>&1 | grep -v warning || true
"$work/trackpower"
