#!/bin/sh
# Mixer groups, VCA faders and mix snapshots on Linux (no Xcode): compiles the real
# Model/MixGroups.swift (and the real TrackColor) against stand-ins for the song's channels, and
# runs R MIX GROUPS (MixGroupsSelfTest): one group per channel and never the master, links,
# relative fader and send moves inside their ranges, the VCA's gain, snapshots that put the mix
# back and leave channels added since alone, and saving. Then checks the wiring: every linked
# control goes through groupPeers (⌥ moves one channel alone), the engine scales each member
# by its group's VCA after the fader, and the song saves its groups and snapshots.
# Usage: tools/mixgroups/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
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
    var mute = false; var solo = false; var sendLevels: [Double] = [0, 0, 0]; var rack = Rack()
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
cat > "$work/main.swift" <<'SWIFT'
import Foundation
let f = MixGroupsSelfTest.failures()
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
rule Engine/AudioEngine.swift "if a.vcaGain != vca { post(.channelVCA(n, gain: vca)) }" "a VCA change reaches the engine on every edit"
rule Engine/AudioGraph.swift "let want: Float = shouldSound ? vcaGain : 0" "the VCA scales the level after the fader, gliding"
rule Model/Project.swift "mixGroups = (try? c.decodeIfPresent([MixGroup].self" "the song saves its groups"
rule Model/Project.swift "mixSnapshots = (try? c.decodeIfPresent([MixSnapshot].self" "the song saves its snapshots"
rule Model/TrackSelection.swift "p.pruneMixGroups()" "deleted tracks leave their groups"
rule UI/AltMixer.swift "MixGroupsKey()" "the mixer shows the Groups key"
rule UI/AltMixer.swift "MixSnapshotsMenu()" "the mixer shows the Snapshots menu"
rule UI/MixerStripParts.swift "MixerGroupMenu(channelID: channelID)" "a strip's menu has Group"
exit $status
