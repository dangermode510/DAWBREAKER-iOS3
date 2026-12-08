#!/bin/sh
# Solo rules on Linux (no Xcode), lifted from the app's sources, not rewritten:
#   Model/TrackRouting.swift  soloedChannels (with Solo Safe), implicitlyMutedChannels,
#                             exclusiveSolo;
#   Model/TrackStacks.swift   stackMuteSolo, stackAncestorIDs;
#   UI/ChannelIndicators.swift IndicationPhase.phase (the one blink every flashing key reads);
#   Model/SwitchSwipe.swift   SwitchSwipeKind, SwitchSwipeRun, applySwipe (swipe across M / S / R).
# Routing comes from a small table in the test (resolvedRouting is replaced by it), so the rules
# are checked on known signal paths: a track sending to an aux, a track into a summing stack.
# Usage: tools/solo/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo "import Foundation"
  echo "enum OutputDestination: Equatable { case stereo, channel(UUID), none }"
  echo "enum TrackKind { case audio, midi, aux }"
  echo "struct Track { var id = UUID(); var name = \"\"; var mute = false; var solo = false; var soloSafe = false; var stackParentID: UUID? = nil; var kind = TrackKind.audio; var recordArmed = false; var frozenClipID: UUID? = nil }"
  echo "struct Project {"
  echo "    var tracks: [Track] = [], buses: [Track] = [], master = Track(name: \"MASTER\")"
  echo "    var routes: [UUID: OutputDestination] = [:], sends: [UUID: [UUID]] = [:]"
  echo "    var allChannels: [Track] { tracks + buses + [master] }"
  echo "    func track(_ id: UUID) -> Track? { allChannels.first { \$0.id == id } }"
  echo "    mutating func update(_ id: UUID, _ edit: (inout Track) -> Void) {"
  echo "        if master.id == id { edit(&master); return }"
  echo "        if let i = tracks.firstIndex(where: { \$0.id == id }) { edit(&tracks[i]); return }"
  echo "        if let i = buses.firstIndex(where: { \$0.id == id }) { edit(&buses[i]) }"
  echo "    }"
  echo "    func resolvedRouting() -> (destinations: [UUID: OutputDestination], edges: [UUID: [UUID]], droppedSends: Set<String>) {"
  echo "        var edges = sends"
  echo "        for (id, d) in routes { if case .channel(let x) = d { edges[id, default: []].append(x) } }"
  echo "        return (routes, edges, [])"
  echo "    }"
  echo "}"
  echo "extension Project {"
  awk '/^    func soloedChannels\(\)/,/^    }$/' "$app/Model/TrackRouting.swift"
  awk '/^    func implicitlyMutedChannels\(\)/,/^    }$/' "$app/Model/TrackRouting.swift"
  echo "    @discardableResult"
  awk '/^    mutating func exclusiveSolo\(/,/^    }$/' "$app/Model/TrackRouting.swift"
  awk '/^    func stackMuteSolo\(/,/^    }$/' "$app/Model/TrackStacks.swift"
  awk '/^    func stackAncestorIDs\(of id: UUID\)/,/^    }$/' "$app/Model/TrackStacks.swift"
  echo "}"
  awk '/^enum SwitchSwipeKind/,/^}$/' "$app/Model/SwitchSwipe.swift"
  awk '/^struct SwitchSwipeRun/,/^}$/' "$app/Model/SwitchSwipe.swift"
  awk '/^struct MomentaryHold/,/^}$/' "$app/Model/SwitchSwipe.swift"
  echo "extension Project {"
  echo "    @discardableResult"
  awk '/^    mutating func applySwipe\(/,/^    }$/' "$app/Model/SwitchSwipe.swift"
  echo "}"
  echo "enum IndicationPhase {"
  grep -F 'static let halfPeriod' "$app/UI/ChannelIndicators.swift"
  awk '/^    static func phase\(at date: Date\)/,/^    }$/' "$app/UI/ChannelIndicators.swift"
  echo "}"
} > "$work/model.swift"
for f in soloedChannels implicitlyMutedChannels exclusiveSolo stackMuteSolo "static func phase" "enum SwitchSwipeKind" "struct SwitchSwipeRun" "struct MomentaryHold" applySwipe; do
  grep -q "$f" "$work/model.swift" || { echo "solo: could not lift $f"; exit 1; }
done
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
func check(_ ok: Bool, _ m: String) { if ok { passed += 1 } else { failed.append(m) } }

// Vox sends to Verb; Drums and Hat play into the Kit summing stack; Click plays alone.
var vox = Track(name: "Vox"), drums = Track(name: "Drums"), hat = Track(name: "Hat"), click = Track(name: "Click")
var kit = Track(name: "Kit"), verb = Track(name: "Verb")
drums.stackParentID = kit.id; hat.stackParentID = kit.id
var p = Project(tracks: [vox, kit, drums, hat, click], buses: [verb])
p.routes = [drums.id: .channel(kit.id), hat.id: .channel(kit.id)]
p.sends = [vox.id: [verb.id]]

check(p.soloedChannels().isEmpty && p.implicitlyMutedChannels().isEmpty, "nothing soloed: no solo path, nothing flashes")

p.update(vox.id) { $0.solo = true }
check(p.soloedChannels() == [vox.id, verb.id], "solo Vox: Vox and the aux it sends to sound")
check(p.implicitlyMutedChannels() == [kit.id, drums.id, hat.id, click.id], "solo Vox: everything else flashes, the aux does not")
check(!p.implicitlyMutedChannels().contains(p.master.id), "the master never flashes")

p.update(click.id) { $0.mute = true }
check(!p.implicitlyMutedChannels().contains(click.id), "an explicitly muted channel shows its own mute, not the solo's")
p.update(click.id) { $0.mute = false }

p.update(click.id) { $0.soloSafe = true }
check(p.soloedChannels().contains(click.id), "Solo Safe: Click keeps sounding through Vox's solo")
check(!p.implicitlyMutedChannels().contains(click.id), "Solo Safe: Click does not flash")
check(p.tracks.first { $0.id == click.id }!.solo == false, "Solo Safe leaves the channel's own Solo off")

p.update(click.id) { $0.soloSafe = false }
p.update(hat.id) { $0.soloSafe = true }
check(p.soloedChannels().isSuperset(of: [hat.id, kit.id]), "Solo Safe: a safe track inside a stack is heard through its stack main")
check(!p.soloedChannels().contains(drums.id) && p.implicitlyMutedChannels().contains(drums.id), "Solo Safe pulls in only where the safe track plays, not what else feeds it")
p.update(hat.id) { $0.soloSafe = false }

p.update(vox.id) { $0.solo = false }
p.update(click.id) { $0.soloSafe = true }
check(p.soloedChannels().isEmpty && p.implicitlyMutedChannels().isEmpty, "Solo Safe alone solos nothing")
p.update(click.id) { $0.soloSafe = false }

p.update(kit.id) { $0.solo = true }
check(p.soloedChannels().isSuperset(of: [kit.id, drums.id, hat.id]), "solo a stack main: what is inside sounds")
check(p.implicitlyMutedChannels() == [vox.id, click.id, verb.id], "solo a stack main: the rest flashes")
p.update(vox.id) { $0.solo = true }
check(p.soloedChannels().isSuperset(of: [kit.id, vox.id, verb.id]), "two solos add up")

// Exclusive Solo.
check(p.exclusiveSolo(click.id) && p.allChannels.filter(\.solo).map(\.id) == [click.id], "Exclusive Solo leaves only the pressed channel soloed")
check(p.implicitlyMutedChannels().contains(vox.id) && p.implicitlyMutedChannels().contains(kit.id), "after Exclusive Solo the others flash")
check(!p.exclusiveSolo(click.id) && !p.allChannels.contains(where: \.solo), "Exclusive Solo on the only soloed channel clears it")
check(p.exclusiveSolo(vox.id) && p.allChannels.filter(\.solo).map(\.id) == [vox.id], "Exclusive Solo with nothing soloed solos the channel")
p.update(p.master.id) { $0.solo = true }
check(p.exclusiveSolo(vox.id) && p.allChannels.filter(\.solo).map(\.id) == [vox.id], "Exclusive Solo takes the master's solo off too")

// The shared blink: lit and dark in turns of halfPeriod, the same for every key at one moment.
let h = IndicationPhase.halfPeriod
let t0 = Date(timeIntervalSinceReferenceDate: 1000 * h + h * 0.25)
check(IndicationPhase.phase(at: t0) != IndicationPhase.phase(at: t0.addingTimeInterval(h)), "the blink changes every half period")
check(IndicationPhase.phase(at: t0) == IndicationPhase.phase(at: t0.addingTimeInterval(2 * h)), "the blink repeats every period")
check(IndicationPhase.phase(at: t0) == IndicationPhase.phase(at: t0.addingTimeInterval(h * 0.5)), "within a half period every key reads the same")
check(h >= 0.25 && h <= 0.6, "the blink is between about 0.8 and 2 flashes a second (\(h) s half period)")

// Swipe across M / S: the first key flips, every key passed takes that same state, each once.
var q = Project(tracks: [Track(name: "A"), Track(name: "B", mute: true), Track(name: "C"), Track(name: "D", solo: true)])
let ta = q.tracks.map(\.id)
var run = SwitchSwipeRun(kind: .mute, start: ta[0], current: false)
check(run.turnOn && q.applySwipe(run, to: ta[0]), "a swipe from an unmuted key mutes it")
check(run.reach(ta[1]) && !q.applySwipe(run, to: ta[1]) && q.tracks[1].mute, "a key already muted stays muted (set, not toggled)")
check(run.reach(ta[2]) && q.applySwipe(run, to: ta[2]) && q.tracks[2].mute, "the next key passed is muted")
check(!run.reach(ta[1]) && !run.reach(ta[0]), "sliding back over a key does nothing again")
check(q.tracks.allSatisfy { !$0.solo || $0.name == "D" } && q.tracks[3].solo, "a mute swipe leaves solos alone")
var off = SwitchSwipeRun(kind: .solo, start: ta[3], current: true)
check(!off.turnOn && q.applySwipe(off, to: ta[3]) && !q.tracks[3].solo, "a swipe from a lit S unsolos")
check(off.reach(ta[0]) && !q.applySwipe(off, to: ta[0]), "unsoloing a key that is not soloed changes nothing")
check(!q.applySwipe(off, to: UUID()), "an unknown channel changes nothing")

// Swipe across R: audio tracks arm (each once, set not toggled); MIDI and frozen tracks are passed over.
var r = Project(tracks: [Track(name: "V1"), Track(name: "V2", recordArmed: true), Track(name: "KEYS", kind: .midi),
                         Track(name: "FROZEN", frozenClipID: UUID()), Track(name: "V3")])
let tr = r.tracks.map(\.id)
var arm = SwitchSwipeRun(kind: .arm, start: tr[0], current: false)
check(arm.turnOn && r.applySwipe(arm, to: tr[0]) && r.tracks[0].recordArmed, "a swipe from an unarmed R arms its audio track")
check(arm.reach(tr[1]) && !r.applySwipe(arm, to: tr[1]) && r.tracks[1].recordArmed, "an armed track stays armed")
check(arm.reach(tr[2]) && !r.applySwipe(arm, to: tr[2]) && !r.tracks[2].recordArmed, "a MIDI track's R is passed over")
check(arm.reach(tr[3]) && !r.applySwipe(arm, to: tr[3]) && !r.tracks[3].recordArmed, "a frozen track is passed over")
check(arm.reach(tr[4]) && r.applySwipe(arm, to: tr[4]) && r.tracks[4].recordArmed, "the next audio track passed is armed")
check(!r.tracks.contains { $0.mute || $0.solo }, "an R swipe leaves mutes and solos alone")
var disarm = SwitchSwipeRun(kind: .arm, start: tr[1], current: true)
check(!disarm.turnOn && r.applySwipe(disarm, to: tr[1]) && !r.tracks[1].recordArmed, "a swipe from a lit R disarms")
check(MomentaryHold.holds(.mute) && MomentaryHold.holds(.solo) && !MomentaryHold.holds(.arm), "M and S hold (momentary); R never does")
check(MomentaryHold.holdSeconds == 0.35, "a hold starts after 0.35 s, as the FX key")
check(SwitchSwipeKind.arm.undoLabel(true) == "Swipe Arm" && SwitchSwipeKind.arm.undoLabel(false) == "Swipe Disarm", "R swipe undo names")

print("solo: \(passed) passed, \(failed.count) failed")
for f in failed { print("FAIL \(f)") }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/model.swift" "$work/main.swift" -o "$work/solo"
"$work/solo"
echo "solo: pass"
