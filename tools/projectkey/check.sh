#!/bin/sh
# One key for the song (Model/ProjectKeyFollow.swift) on Linux, no Xcode: compiles the follow
# rule with the real MusicalKey and scales (Model/Project.swift, Model/Scales.swift), the kit's
# saved state (Engine/KitCore.swift) and small stand-ins for the project's racks, then checks:
# a new PITCHLINE, TUNE or KEYMAP takes the project's key and scale, every key change from
# anywhere moves the following plug-ins (every root × every scale lands on the same notes as the
# project), a plug-in that does not follow keeps its own key, picking KEY or SCALE by hand turns
# following off, turning it back on takes the project's key, a preset does not stop it following,
# and the cost of the rule on a 100-track song (it runs on every committed edit). Source rules:
# every commit, every module parameter, every kit face edit and every host control goes through it.
# Usage: tools/projectkey/check.sh [path/to/swiftc]   (Swift 6.0.3 works)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
{ echo "import Foundation"
  awk '/^struct MusicalKey/,/^}/' "$app/Model/Project.swift"
  awk '/^struct KitExtras/,/^}/' "$app/Engine/KitCore.swift"
  awk '/^struct KitState/,/^}/' "$app/Engine/KitCore.swift"
  sed '1,2d' "$app/Model/ProjectKeyFollow.swift"
  cat <<'SWIFT'
struct ParameterID: Hashable {
    let rawValue: String
    init(_ v: String) { rawValue = v }
}
typealias ParameterValues = [ParameterID: Double]
enum PluginSource: Equatable {
    case internalModule(typeID: String), auv3(String)
    var internalTypeID: String? { if case .internalModule(let t) = self { return t }; return nil }
}
struct RackSlot: Equatable {
    var instanceID = UUID()
    var source: PluginSource
    var parameters: ParameterValues = [:]
    var auState: Data? = nil
    var isStock: Bool { source.internalTypeID == "danger.pitchline" || source.internalTypeID == "danger.resonance" }
}
struct MidiSlot: Equatable {
    var instanceID = UUID()
    var source: PluginSource
    var parameters: ParameterValues = [:]
}
struct Rack: Equatable { var slots: [RackSlot?] = Array(repeating: nil, count: 12) }
struct MidiRack: Equatable { var slots: [MidiSlot?] = Array(repeating: nil, count: 8) }
struct Track: Equatable {
    var id = UUID()
    var rack = Rack()
    var midiRack = MidiRack()
}
struct Project: Equatable {
    var key = MusicalKey()
    var tracks: [Track] = []
    var buses: [Track] = []
    var master = Track()
SWIFT
  awk '/^    var allChannels: /,/^    }$/' "$app/Model/Project.swift" | sed -n '1p'
  awk '/^    func track\(_ id: UUID\) -> Track\? \{/,/^    }$/' "$app/Model/Project.swift"
  awk '/^    mutating func update\(_ id: UUID, _ edit: \(inout Track\) -> Void\) \{/,/^    }$/' "$app/Model/Project.swift"
  echo "}"
} > "$work/model.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ msg: String) { if ok { passed += 1 } else { failed.append(msg) } }

let pl = ProjectKeyFollow.link("danger.pitchline")!, tune = ProjectKeyFollow.link("danger.tune")!, keymap = ProjectKeyFollow.link("danger.keymap")!, resonance = ProjectKeyFollow.link("danger.resonance")!
func kit(_ s: RackSlot?) -> [String: Double] { KitState.decoded(s?.auState)?.values ?? [:] }
func named(_ v: ParameterValues) -> [String: Double] { v.stringKeyed }
func maskOf(_ v: [String: Double], _ l: ProjectKeyFollow.Link) -> UInt16 {
    MusicScale.all[Int(v[l.scale] ?? 0)].mask(root: Int(v[l.root] ?? 0))
}

// A song in D minor with a new PITCHLINE (no saved state yet), TUNE and KEYMAP.
var p = Project()
p.key = MusicalKey(root: 2, minor: true, scaleID: "minor")
var t = Track()
t.rack.slots[8] = RackSlot(source: .internalModule(typeID: "danger.pitchline"))
t.rack.slots[7] = RackSlot(source: .internalModule(typeID: "danger.resonance"))
t.rack.slots[0] = RackSlot(source: .internalModule(typeID: "danger.tune"), parameters: [ParameterID("tune.root"): 0, ParameterID("tune.scale"): 0, ParameterID("tune.followkey"): 1])
t.midiRack.slots[0] = MidiSlot(source: .internalModule(typeID: "danger.keymap"), parameters: [ParameterID("keymap.root"): 0, ParameterID("keymap.scale"): 0])
p.tracks = [t]
ProjectKeyFollow.apply(to: &p)
var r = p.tracks[0]
check(kit(r.rack.slots[8])["pitchline.root"] == 2 && kit(r.rack.slots[8])["pitchline.scale"] == 1, "R PROJECT KEY: a new PITCHLINE must open in the project's key (D Natural Minor)")
check(kit(r.rack.slots[7])["rs.root"] == 2 && kit(r.rack.slots[7])["rs.scale"] == 1,
      "R PROJECT KEY: a new RESONANCE must open in the project's key")
check(kit(r.rack.slots[7])["rs.songkey"] == 1, "R PROJECT KEY: a new RESONANCE saves its follow switch on")
check(named(r.rack.slots[0]!.parameters)["tune.root"] == 2 && named(r.rack.slots[0]!.parameters)["tune.scale"] == 1, "R PROJECT KEY: TUNE must take the project's key")
check(named(r.midiRack.slots[0]!.parameters)["keymap.root"] == 2, "R PROJECT KEY: KEYMAP (no switch saved yet) must take the project's key")

// Every root × every scale: the toolbar's key moves them all, onto the same notes as the project.
var every = true
for scale in MusicScale.all {
    for root in 0..<12 {
        p.key.root = root; p.key.scaleID = scale.id; p.key.minor = scale.id.contains("minor")
        ProjectKeyFollow.apply(to: &p)
        let tr = p.tracks[0]
        let want = p.key.mask
        if MusicScale.all[p.key.scaleIndex].id != scale.id { every = false }
        if maskOf(kit(tr.rack.slots[8]), pl) != want || maskOf(kit(tr.rack.slots[7]), resonance) != want
            || maskOf(named(tr.rack.slots[0]!.parameters), tune) != want
            || maskOf(named(tr.midiRack.slots[0]!.parameters), keymap) != want { every = false }
    }
}
check(every, "R PROJECT KEY: every root and scale on the toolbar must move PITCHLINE, TUNE, KEYMAP and RESONANCE onto the project's notes")
// Old saved RESONANCE patches had no follow control: retain their tuning, and save an off switch.
var oldResonance = KitState(); oldResonance.values = ["rs.root": 9, "rs.scale": 10, "rs.voices": 7]
p.tracks[0].rack.slots[6] = RackSlot(source: .internalModule(typeID: "danger.resonance"), auState: oldResonance.encoded())
ProjectKeyFollow.apply(to: &p)
check(kit(p.tracks[0].rack.slots[6])["rs.root"] == 9 && kit(p.tracks[0].rack.slots[6])["rs.scale"] == 10
      && kit(p.tracks[0].rack.slots[6])["rs.songkey"] == 0,
      "R PROJECT KEY: a legacy RESONANCE patch retains its saved root and scale with follow off")
p.key.root = 3
ProjectKeyFollow.apply(to: &p)
check(kit(p.tracks[0].rack.slots[6])["rs.root"] == 9 && kit(p.tracks[0].rack.slots[6])["rs.scale"] == 10,
      "R PROJECT KEY: a migrated RESONANCE patch stays independently tuned after a key change")
var followedResonance = kit(p.tracks[0].rack.slots[6]); followedResonance["rs.songkey"] = 1
p.tracks[0].rack.slots[6]?.auState = KitState(values: followedResonance).encoded()
ProjectKeyFollow.apply(to: &p)
check(kit(p.tracks[0].rack.slots[6])["rs.root"] == Double(p.key.root) && kit(p.tracks[0].rack.slots[6])["rs.scale"] == Double(p.key.scaleIndex),
      "R PROJECT KEY: enabling follow on legacy RESONANCE takes the project key")
// A song from before scale IDs (Major / Minor only) maps too.
p.key = MusicalKey(root: 9, minor: true, scaleID: nil)
ProjectKeyFollow.apply(to: &p)
check(kit(p.tracks[0].rack.slots[8])["pitchline.root"] == 9 && MusicScale.all[Int(kit(p.tracks[0].rack.slots[8])["pitchline.scale"]!)].id == "minor",
      "R PROJECT KEY: an older song's A minor must reach PITCHLINE as A Natural Minor")

// Settled: applying again changes nothing (no edit churn, no save churn).
let settled = p
ProjectKeyFollow.apply(to: &p)
check(p == settled, "R PROJECT KEY: the rule must leave a settled song exactly as it is")

// A plug-in with the switch off keeps its own key.
var off = KitState(); off.values = ["pitchline.root": 7, "pitchline.scale": 0, "pitchline.songkey": 0]
p.tracks[0].rack.slots[9] = RackSlot(source: .internalModule(typeID: "danger.pitchline"), auState: off.encoded())
p.tracks[0].midiRack.slots[1] = MidiSlot(source: .internalModule(typeID: "danger.keymap"), parameters: [ParameterID("keymap.root"): 4, ParameterID("keymap.follow"): 0])
p.key = MusicalKey(root: 5, minor: false, scaleID: "major")
ProjectKeyFollow.apply(to: &p)
check(kit(p.tracks[0].rack.slots[9])["pitchline.root"] == 7, "R PROJECT KEY: a PITCHLINE set to its own key must keep it")
check(named(p.tracks[0].midiRack.slots[1]!.parameters)["keymap.root"] == 4, "R PROJECT KEY: a KEYMAP set to its own key must keep it")
check(kit(p.tracks[0].rack.slots[8])["pitchline.root"] == 5, "R PROJECT KEY: the following PITCHLINE beside it must still move")
// Buses and the master follow as well.
p.master.rack.slots[8] = RackSlot(source: .internalModule(typeID: "danger.pitchline"))
ProjectKeyFollow.apply(to: &p)
check(kit(p.master.rack.slots[8])["pitchline.root"] == 5, "R PROJECT KEY: a PITCHLINE on the master must follow too")
// Plug-ins without a key are never touched.
p.tracks[0].rack.slots[10] = RackSlot(source: .internalModule(typeID: "danger.defuse"))
ProjectKeyFollow.apply(to: &p)
check(p.tracks[0].rack.slots[10]?.auState == nil, "R PROJECT KEY: a plug-in with no key must be left alone")

// Hand edits (C major project).
let base: [String: Double] = ["pitchline.root": 0, "pitchline.scale": 0, "pitchline.songkey": 1, "pitchline.speed": 20]
var e = base; e["pitchline.root"] = 9
check(ProjectKeyFollow.handEdit(&e, old: base, pl, root: 0, scaleIndex: 0) && e["pitchline.songkey"] == 0 && e["pitchline.root"] == 9,
      "R PROJECT KEY: picking a KEY on the face must turn following off and keep the pick")
e = base; e["pitchline.scale"] = 3
check(ProjectKeyFollow.handEdit(&e, old: base, pl, root: 0, scaleIndex: 0) && e["pitchline.songkey"] == 0 && e["pitchline.scale"] == 3,
      "R PROJECT KEY: picking a SCALE on the face must turn following off and keep the pick")
e = base; e["pitchline.speed"] = 50
check(!ProjectKeyFollow.handEdit(&e, old: base, pl, root: 0, scaleIndex: 0) && e["pitchline.songkey"] == 1,
      "R PROJECT KEY: turning another knob must leave it following")
var was = base; was["pitchline.songkey"] = 0; was["pitchline.root"] = 9
e = was; e["pitchline.songkey"] = 1
check(ProjectKeyFollow.handEdit(&e, old: was, pl, root: 4, scaleIndex: 1) && e["pitchline.root"] == 4 && e["pitchline.scale"] == 1,
      "R PROJECT KEY: turning FOLLOW PROJECT KEY back on must take the project's key at once")
e = was; e["pitchline.root"] = 2
check(!ProjectKeyFollow.handEdit(&e, old: was, pl, root: 4, scaleIndex: 1) && e["pitchline.root"] == 2,
      "R PROJECT KEY: with following off, a picked key must stay as picked")
e = base; e["pitchline.root"] = 11; e["pitchline.speed"] = 80; e["pitchline.mix"] = 50
check(ProjectKeyFollow.handEdit(&e, old: base, pl, root: 0, scaleIndex: 0) && e["pitchline.songkey"] == 1 && e["pitchline.root"] == 0,
      "R PROJECT KEY: a preset (many values at once) must not stop it following; its key gives way to the project's")
e = base; e["pitchline.songkey"] = 0
check(!ProjectKeyFollow.handEdit(&e, old: base, pl, root: 0, scaleIndex: 0) && e["pitchline.root"] == 0,
      "R PROJECT KEY: turning following off must keep the key it had (nothing jumps)")

// CPU: the rule runs on every committed edit. 100 tracks, each with a PITCHLINE, a TUNE, a
// KEYMAP and five plug-ins without a key, settled (the usual case) and after a key change.
var big = Project()
for _ in 0..<100 {
    var tr = Track()
    tr.rack.slots[0] = RackSlot(source: .internalModule(typeID: "danger.tune"))
    for i in 1..<6 { tr.rack.slots[i] = RackSlot(source: .internalModule(typeID: "danger.other\(i)")) }
    tr.rack.slots[8] = RackSlot(source: .internalModule(typeID: "danger.pitchline"))
    tr.midiRack.slots[0] = MidiSlot(source: .internalModule(typeID: "danger.keymap"))
    big.tracks.append(tr)
}
ProjectKeyFollow.apply(to: &big)
var t0 = Date()
for _ in 0..<20 { ProjectKeyFollow.apply(to: &big) }
let settledMs = Date().timeIntervalSince(t0) / 20 * 1000
t0 = Date()
for k in 0..<20 { big.key.root = k % 12; ProjectKeyFollow.apply(to: &big) }
let changeMs = Date().timeIntervalSince(t0) / 20 * 1000
print(String(format: "projectkey CPU: 100 tracks × (PITCHLINE + TUNE + KEYMAP + 5 others): settled %.2f ms per edit, key change %.2f ms", settledMs, changeMs))
check(settledMs < 4, "R PROJECT KEY CPU: the rule on a settled 100-track song must cost under 4 ms per edit (\(settledMs))")
check(changeMs < 15, "R PROJECT KEY CPU: a key change across 100 tracks must cost under 15 ms (\(changeMs))")

print("projectkey: \(passed) passed, \(failed.count) failed")
for f in failed { print("  FAIL " + f) }
exit(failed.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -O -swift-version 5 "$work/model.swift" "$app/Model/Scales.swift" "$work/main.swift" -o "$work/projectkey"
"$work/projectkey"

# Source rules: every way a key can change goes through the rule.
bad=0
rule() { if ! grep -q "$2" "$app/$1"; then echo "  FAIL source: $3"; bad=1; fi; }
rule Model/Session.swift 'ProjectKeyFollow.apply(to: &newProject)' "every committed song (edit, undo, redo, open) must run the follow rule"
rule Model/Session+Controls.swift 'settleKeyFollow(instance: instance' "a module parameter (TUNE, KEYMAP) moved by hand must go through the rule"
rule Model/Session+Controls.swift 'let data = keyFollowHandEdit(instance: instance' "a kit face edit (PITCHLINE) must go through the rule"
rule Model/Session+PluginControls.swift 'keyFollowHandEdit(instance: instance, typeID: type' "a Quick Track card or learned control on PITCHLINE must go through the rule"
rule Engine/Kit/PitchLineDSP.swift '.toggle("pitchline.songkey", "FOLLOW PROJECT KEY", on: true)' "PITCHLINE must follow the project's key by default"
rule Catalog/Modules/PitchModules.swift '.toggle("tune.followkey", label: "SONG KEY", defaultOn: true)' "TUNE must follow the project's key by default"
rule Catalog/Modules/MidiModules.swift '.toggle("keymap.follow", label: "PROJECT KEY", defaultOn: true)' "KEYMAP must follow the project's key by default"
rule Engine/Kit/PitchLineDSP.swift '.toggle("pitchline.songkey", "FOLLOW PROJECT KEY", on: true)' "PITCHLINE's face must show the follow switch (its approved face's FOLLOW PROJECT KEY binds it by name)"
rule Catalog/Modules/MidiModules.swift 'label: "PROJECT KEY"' "KEYMAP's face must show the follow switch (its approved face's PROJECT KEY binds it by name)"
# The plug-ins list their scales in the project's order, so a SCALE value is a project scale.
for f in Engine/Kit/PitchLineDSP.swift Catalog/Modules/PitchModules.swift Catalog/Modules/MidiModules.swift; do
  rule "$f" 'MusicScale.all.map' "$f must list its scales from MusicScale.all"
done
echo "projectkey source rules: $([ $bad = 0 ] && echo passed || echo FAILED)"
rm -rf "$work"
[ $bad = 0 ]
