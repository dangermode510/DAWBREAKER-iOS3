#!/bin/sh
# Mixer groups, VCA faders and mix snapshots on Linux (no Xcode): compiles the real
# Model/MixGroups.swift (and the real TrackColor) against stand-ins for the song's channels, and
# runs R MIX GROUPS (MixGroupsSelfTest): one group per channel and never the master, links,
# relative fader and send moves inside their ranges, the VCA's gain, snapshots that put the mix
# back and leave channels added since alone, and saving. Then checks the wiring: every linked
# control goes through groupPeers (⌥ moves one channel alone), the engine scales each member
# by its group's VCA after the fader, and the song saves its groups and snapshots.
# Also compiles the real record-arm setter and group lookup, checking linked targets and
# the single edit transaction. Parse the recording source to catch closure-scope errors.
# Usage: tools/mixgroups/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
"$swiftc" -frontend -parse "$app/Model/Session+Record.swift"
{
  echo "import Foundation"
  awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  cat <<'SWIFT'
enum TrackKind: Codable { case audio, midi, bus, master }
struct RackSlot: Equatable { var bypassed = false }
struct Rack: Equatable { var slots: [RackSlot?] = [] }
struct Track: Equatable {
    var id = UUID(); var name: String; var kind: TrackKind; var color: TrackColor = .amber
    var faderDecibels = 0.0; var pan = 0.0; var stereoWidth = 1.0; var inputTrimDecibels = 0.0
    var mute = false; var solo = false; var recordArmed = false
    var sendLevels: [Double] = [0, 0, 0]; var rack = Rack()
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
}
struct Project: Equatable {
    var tracks: [Track] = []
    var buses: [Track] = []
    var master = Track(name: "MASTER", kind: .master)
    var mixGroups: [MixGroup] = []
    var mixSnapshots: [MixSnapshot] = []
    var allChannels: [Track] { tracks + buses + [master] }
    func track(_ id: UUID) -> Track? {
        if master.id == id { return master }
        return tracks.first { $0.id == id } ?? buses.first { $0.id == id }
    }
    mutating func update(_ id: UUID, _ edit: (inout Track) -> Void) {
        if master.id == id { edit(&master); return }
        if let i = tracks.firstIndex(where: { $0.id == id }) { edit(&tracks[i]); return }
        if let i = buses.firstIndex(where: { $0.id == id }) { edit(&buses[i]) }
    }
}
SWIFT
} > "$work/stubs.swift"
{
  cat <<'SWIFT'
final class Session {
    var project = Project()
    var optionHeld = false
    var edits: [(label: String, before: Project)] = []
    func edit(_ label: String, _ change: (inout Project) -> Void) {
        edits.append((label, project))
        change(&project)
    }
    func testArm(_ id: UUID, _ on: Bool) { setArm(id, on) }
SWIFT
  awk '/^    func groupPeers\(/,/^    }/' "$app/Model/Session+MixGroups.swift"
  awk '/^    private func setArm\(/,/^    }/' "$app/Model/Session+Record.swift"
  echo '}'
} >> "$work/stubs.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var f = MixGroupsSelfTest.failures()
func check(_ condition: Bool, _ message: String) { if !condition { f.append(message) } }
let s = Session()
let a = Track(name: "A", kind: .audio), b = Track(name: "B", kind: .audio)
let midi = Track(name: "MIDI", kind: .midi), unlinked = Track(name: "Unlinked", kind: .audio)
let bus = Track(name: "Bus", kind: .bus)
s.project.tracks = [a, b, midi, unlinked]
s.project.buses = [bus]
var group = MixGroup(name: "Recording")
// Include a stale ID and malformed master membership to exercise the track-only filter.
group.members = [a.id, bus.id, b.id, UUID(), midi.id, s.project.master.id]
group.linksArm = true
s.project.mixGroups = [group]
let initial = s.project
s.testArm(a.id, true)
check(s.project.tracks.map(\.recordArmed) == [true, true, true, false], "ARM reaches linked audio and MIDI tracks only")
check(!s.project.buses[0].recordArmed && !s.project.master.recordArmed, "ARM never reaches buses or master")
check(s.edits.count == 1 && s.edits.last?.label == "Arm" && s.edits.last?.before == initial,
      "group arming uses one edit with the original project for undo")
let armed = s.project
s.testArm(a.id, false)
check(s.project == initial, "DISARM restores all linked tracks")
check(s.edits.count == 2 && s.edits.last?.label == "Disarm" && s.edits.last?.before == armed,
      "group disarming uses one edit with the armed project for undo")
s.optionHeld = true
s.testArm(a.id, true)
check(s.project.tracks.map(\.recordArmed) == [true, false, false, false], "Option arms the selected track alone")
s.testArm(a.id, false)
s.optionHeld = false
s.project.mixGroups[0].linksArm = false
s.testArm(a.id, true)
check(s.project.tracks.map(\.recordArmed) == [true, false, false, false], "ARM disabled leaves peers alone")
s.testArm(a.id, false)
s.project.mixGroups[0].linksArm = true
s.testArm(unlinked.id, true)
check(s.project.tracks.map(\.recordArmed) == [false, false, false, true], "an ungrouped track arms alone")
for m in f { print("  FAIL R MIX GROUPS: " + m) }
print(f.isEmpty ? "R MIX GROUPS: pass" : "R MIX GROUPS: \(f.count) FAILED")
exit(f.isEmpty ? 0 : 1)
SWIFT
"$swiftc" "$work/stubs.swift" "$app/Model/MixGroups.swift" "$work/main.swift" -o "$work/groups" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
status=0
"$work/groups" || status=1
cd "$app"
rule() { grep -qF "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Model/Session+MixGroups.swift "optionHeld ? [] : project.linkedPeers(channelID, link)" "⌥ moves one channel alone"
rule Model/Session+Controls.swift "for peer in groupPeers(channelID, .volume)" "a fader moves its group's other faders"
rule Model/Session+Controls.swift "for peer in groupPeers(channelID, .pan)" "a pan moves its group's other pans"
rule Model/Session+Controls.swift "for peer in groupPeers(channelID, .sends)" "a send moves its group's other sends"
rule Model/Session+Tracks.swift "groupPeers(channelID, .mute)" "mute follows the group"
rule Model/Session+Tracks.swift "groupPeers(channelID, .solo)" "solo follows the group"
rule Model/Session+Record.swift "groupPeers(trackID, .arm)" "arm follows the group"
rule Engine/AudioEngine.swift "let vca = project.vcaGain(track.id)" "the engine reads each channel's VCA gain"
rule Engine/AudioEngine.swift "if a.vcaGain != vca || (a.vcaAutomated && vcaLane == nil) { post(.channelVCA(n, gain: vca)) }" "a VCA change reaches the engine on every edit"
rule Engine/AudioGraph.swift "let want: Float = shouldSound ? vcaGain : 0" "the VCA scales the level after the fader, gliding"
rule Model/Project.swift "mixGroups = (try? c.decodeIfPresent([MixGroup].self" "the song saves its groups"
rule Model/Project.swift "mixSnapshots = (try? c.decodeIfPresent([MixSnapshot].self" "the song saves its snapshots"
rule Model/TrackSelection.swift "q.pruneMixGroups()" "deleted tracks leave their groups"
rule UI/AltMixer.swift "MixGroupsKey()" "the mixer shows the Groups key"
rule UI/AltMixer.swift "MixSnapshotsMenu()" "the mixer shows the Snapshots menu"
rule UI/MixerStripParts.swift "MixerGroupMenu(channelID: channelID)" "a strip's menu has Group"
exit $status
