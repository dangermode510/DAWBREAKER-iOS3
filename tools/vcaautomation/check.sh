#!/bin/sh
# VCA automation and the mixer's VCA strips on Linux (no Xcode): compiles the real
# Model/VCAAutomation.swift and Model/MixGroups.swift with the real automation point, lane,
# curve and modes lifted out of the app, against stand-ins for the song's channels, and runs
# R VCA AUTOMATION (VCAAutomationSelfTest): the lane plays on every member from the group's
# first channel in that channel's mode; a group with its VCA off, a lane switched off, or the
# mode OFF plays nothing; the lane moves to the next member when the first leaves or is
# deleted; strays and a deleted group's lane go; other lanes stay; the dB law; saving.
# R MIX GROUPS runs too (the VCA's range now matches a channel fader's). Then checks the
# wiring: the engine plays the lane on every member and gives the fader's level back when it
# stops, the VCA fader writes the lane, group edits keep the lanes, the mixer shows the strips.
# Usage: tools/vcaautomation/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo "import Foundation"
  awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  awk '/^enum AutomationCurve /,/^}/' "$app/Engine/AudioGraph.swift" "$app/Model/SpacesRoom.swift"
  awk '/^struct AutomationPoint: /,/^}/; /^extension AutomationPoint /,/^}/; /^struct AutomationLane: /,/^}/; /^enum AutomationMode: /,/^}/' "$app/Model/Automation.swift"
  cat <<'SWIFT'
enum AutomationTarget: Codable, Hashable {
    case volume, pan
    case vca(group: UUID)
    var isVCA: Bool { if case .vca = self { return true }; return false }
}
enum TrackKind: Codable { case audio, midi, bus, master }
struct RackSlot: Equatable { var bypassed = false }
struct Rack: Equatable { var slots: [RackSlot?] = [] }
struct Track: Equatable {
    var id = UUID(); var name: String; var kind: TrackKind; var color: TrackColor = .amber
    var faderDecibels = 0.0; var pan = 0.0; var stereoWidth = 1.0; var inputTrimDecibels = 0.0
    var mute = false; var solo = false; var recordArmed = false
    var sendLevels: [Double] = [0, 0, 0]; var rack = Rack()
    var automation: [AutomationLane] = []
    var automationMode: AutomationMode = .read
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
var status: Int32 = 0
for (name, f) in [("R VCA AUTOMATION", VCAAutomationSelfTest.failures()), ("R MIX GROUPS", MixGroupsSelfTest.failures())] {
    for m in f { print("  FAIL \(name): " + m) }
    print(f.isEmpty ? "\(name): pass" : "\(name): \(f.count) FAILED")
    if !f.isEmpty { status = 1 }
}
exit(status)
SWIFT
"$swiftc" "$work/stubs.swift" "$app/Model/MixGroups.swift" "$app/Model/VCAAutomation.swift" "$work/main.swift" -o "$work/vca" > "$work/build.log" 2>&1 || { cat "$work/build.log"; exit 1; }
status=0
"$work/vca" || status=1
cd "$app"
rule() { grep -qF "$2" "$1" || { echo "  FAIL $3 ($1)"; status=1; }; }
rule Model/Automation.swift 'case vca(group: UUID)' "the VCA is an automation target"
rule Model/Automation.swift 'case .vca: return MixGroups.vcaFloor...MixGroups.vcaCeiling' "the lane's range is the VCA fader's"
rule Engine/AudioEngine.swift 'let vcaLane = project.vcaLane(for: track.id)' "every member plays its group's lane"
rule Engine/AudioEngine.swift 'suspendedAutomation.contains(AutomationPassKey(channel: v.holder, target: v.lane.target))' "a VCA lane being written stands aside"
rule Engine/AudioEngine.swift 'autoLanes.append(AutomationPlan.Lane(target: .vca(floor: MixGroups.vcaFloor, muted: v.group.vcaMute)' "the lane goes into the member's plan"
rule Engine/AudioEngine.swift '(a.vcaAutomated && vcaLane == nil)' "the VCA's own level comes back when the lane stops"
rule Engine/AudioGraph.swift 'case .vca(let floor, let muted): if let v = changed(i, beat) { node.vcaGain = AutomationPlan.vcaGain(v, floor: floor, muted: muted) }' "the audio thread plays the lane on the strip"
rule Engine/AudioGraph.swift 'muted || decibels <= floor ? 0 : Float(Gain.linear(fromDecibels: decibels))' "the lane plays the fader's law"
rule Model/Session+MixGroups.swift 'latch(holder, .vca(group: groupID), v)' "the VCA fader writes the lane"
rule Model/Session+MixGroups.swift 'p.keepingVCALanes { $0.setMixGroup(channels, groupID) }' "joining and leaving keep the lane"
rule Model/Session+MixGroups.swift 'p.tidyVCALanes()' "a deleted group's lane goes"
rule Model/TrackSelection.swift 'q.pruneMixGroups()' "deleting tracks keeps the lane on the group"
rule Model/TrackSelection.swift 't.automation.removeAll { $0.target.isVCA }' "a duplicated track leaves the VCA lane behind"
rule Model/Session+Sends.swift 'p.tidyVCALanes(carrying: vcaLanes)' "removing an aux keeps the lane on the group"
rule Model/Session+PluginControls.swift 'out.insert(.vca(group: g.id), at: 2)' "the first channel's lane menu offers the VCA"
rule UI/AltMixer.swift 'MixerVCAStrips(groups: vcas, height: stripHeight,' "the mixer shows the VCA strips"
rule UI/AltMixer.swift 'availableWidth: max(0, columnWidth - 12 - ShownScrollBar.room)' "the VCA strips fit the visible mixer column"
rule UI/MixerVCAStrips.swift 'session.setVCALevel(group.id, decibels: $0)' "the strip's fader moves the VCA"
rule UI/MixerVCAStrips.swift 'session.endGesture(label: "VCA")' "a VCA drag is one undo step"
exit $status
