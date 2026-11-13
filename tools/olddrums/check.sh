#!/bin/sh
# Songs saved with the old built-in drum machine (removed 2026-11-13) open as Step Sequencer stacks:
# compiles Model/SequencerMigration.swift, Model/BeatGrid.swift, Model/DrumKitLibrary.swift (reading
# Resources/DrumKits straight from disk), the SequencerLanes builders and Project's lane rules out of
# Model/Session+BeatSequencer.swift, and Tests/SequencerMigrationSelfTest.swift (R OLD DRUMS) with
# stand-ins for Track, Project, slots and ProjectStore.migrate's order. Also: no drum machine plug-in
# code is left in the app (R OLD DRUMS GONE).
# Usage: tools/olddrums/check.sh [path/to/swiftc]   (or SWIFTC=...)
set -e
here=$(cd "$(dirname "$0")" && pwd)
app=$(cd "$here/../../DAWBREAKER.swiftpm" && pwd)
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT

# R OLD DRUMS GONE: nothing of the plug-in remains.
for gone in Stock/BreakBoss Stock/BreaKingStock.swift Resources/BreakBoss Tests/BreaKingSelfTest.swift; do
  [ ! -e "$app/$gone" ] || { echo "FAIL R OLD DRUMS GONE: $gone is back"; exit 1; }
done
if grep -rlE 'KnockEngine|KnockController|KnockState|KParam|BBFaceplate|BusProcessor|BreaKingStock|BreaKingInstance' --include=*.swift "$app" > "$work/hits"; then
  echo "FAIL R OLD DRUMS GONE: drum machine plug-in code in:"; cat "$work/hits"; exit 1
fi
grep -q '"danger.breakboss"' "$app/Model/GetStartedText.swift" && { echo "FAIL R OLD DRUMS GONE: Get Started still describes it"; exit 1; }
echo "drum machine plug-in: gone (code, face, sounds, Get Started)"

{ echo "import Foundation"; awk '/^enum SequencerLanes \{/,/^}$/' "$app/Model/Session+BeatSequencer.swift"; } > "$work/lanes.swift"
grep -q 'static func kitLanes' "$work/lanes.swift" || { echo "FAIL: SequencerLanes not found in Session+BeatSequencer.swift"; exit 1; }
# Model/DrumKitLibrary.swift reading its JSON and sounds from Resources/DrumKits (no app bundle here).
python3 - "$app" "$work" <<'PY'
import sys
app, work = sys.argv[1], sys.argv[2]
s = open(f"{app}/Model/DrumKitLibrary.swift").read()
i, j = s.index("    static func resourceURL("), s.index("    private static func ordered")
s = s[:i] + f'''    static func resourceURL(_ name: String, _ ext: String) -> URL? {{
        for d in ["{app}/Resources/DrumKits", "{app}/Resources/DrumKits/Samples"] {{
            let u = URL(fileURLWithPath: d + "/" + name + "." + ext)
            if FileManager.default.fileExists(atPath: u.path) {{ return u }}
        }}
        return nil
    }}

''' + s[j:]
open(f"{work}/kits.swift", "w").write(s)
PY
{
cat <<'SWIFT'
import Foundation
enum RegionKind: String, Codable { case midi, audio }
struct MidiNote: Codable, Equatable, Identifiable, Hashable {
    var id: UUID = UUID()
    var pitch: Int
    var startBeats: Double
    var lengthBeats: Double
    var velocity: Int = 100
    var chance: Double? = nil
    var endBeats: Double { startBeats + lengthBeats }
    static let minimumLengthBeats = 1.0 / 16
}
struct MidiControl: Codable, Equatable {}
struct MidiRegionTake: Codable, Equatable {}
struct Region: Equatable, Identifiable {
    var id: UUID = UUID()
    var kind: RegionKind
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats: Double = 0
    var looped = false
    var loopLengthBeats: Double = 0
    var notes: [MidiNote] = []
    var controls: [MidiControl] = []
    var midiTakes: [MidiRegionTake] = []
    var swing: Double = 0
    var muted = false
    var endBeats: Double { startBeats + lengthBeats }
}
enum TrackKind { case audio, midi, bus }
enum TrackStackKind { case folder, summing }
enum TrackColor: String, CaseIterable { case amber, blue, green, red, violet, teal, orange, grey }
struct AUv3Component: Equatable { var type: UInt32; var subType: UInt32; var manufacturer: UInt32; var name: String; var manufacturerName: String }
enum PluginSource: Equatable {
    case internalModule(typeID: String), auv3(AUv3Component)
    var internalTypeID: String? { if case .internalModule(let id) = self { return id }; return nil }
}
struct InstrumentSlot: Equatable { var instanceID = UUID(); var source: PluginSource; var auState: Data? = nil }
struct MidiSlot: Equatable { var source: PluginSource }
struct MidiRack: Equatable { var slots: [MidiSlot?] = Array(repeating: nil, count: 8) }
enum AutomationTarget: Equatable { case parameter(UUID, String), volume }
struct AutomationLane: Equatable { var target: AutomationTarget }
struct Articulation: Equatable {}
struct Track: Equatable, Identifiable {
    var id = UUID(); var name: String; var kind: TrackKind
    var faderDecibels = 0.0; var recordArmed = false
    var midiRack = MidiRack(); var instrument: InstrumentSlot? = nil; var regions: [Region] = []
    var color: TrackColor = .amber; var icon: String? = nil; var frozenClipID: UUID? = nil
    var automation: [AutomationLane] = []; var articulation: Articulation? = nil
    var stackKind: TrackStackKind? = nil; var stackParentID: UUID? = nil; var stackCollapsed = false
    var sequencer: BeatSequencer? = nil; var seqLane: BeatLane? = nil
    var internalMidiIn: UUID? = nil; var midiInputDevice: String? = nil; var midiInputChannel: Int? = nil
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
    var sortedRegions: [Region] { regions.sorted { $0.startBeats < $1.startBeats } }
}
struct Project {
    var name: String; var tracks: [Track] = []
    static func new(name: String) -> Project { Project(name: name) }
    func track(_ id: UUID) -> Track? { tracks.first { $0.id == id } }
    mutating func normalizeStacks() {
        var children: [UUID: [Track]] = [:]; var roots: [Track] = []
        for t in tracks { if let p = t.stackParentID { children[p, default: []].append(t) } else { roots.append(t) } }
        var ordered: [Track] = []
        func walk(_ t: Track) { ordered.append(t); for c in children[t.id] ?? [] { walk(c) } }
        for r in roots { walk(r) }
        if ordered.count == tracks.count { tracks = ordered }
    }
}
extension Project {
SWIFT
for f in lanePattern migrateLanePatterns sequencerRows isSequencerRow; do
  awk "/    (static |mutating )?func $f/,/^    }$/" "$app/Model/Session+BeatSequencer.swift"
done
echo "}"; echo "final class Session {"
for f in laneRoot writeLane; do
  awk "/    static func $f/,/^    }$/" "$app/Model/Session+BeatSequencer.swift"
done
echo "}"
cat <<'SWIFT'
struct QSPatch { var rootKey = 60 }
enum QuickSamplerHost {
    static func importFile(_ url: URL) -> String? { "QuickSampler-" + url.lastPathComponent }
    static func patch(fileName: String, sampleName: String) -> QSPatch { QSPatch() }
}
enum QuickSamplerStock {
    static let typeID = "danger.quicksampler"
    static func encode(_ p: QSPatch) -> Data? { Data([UInt8(p.rootKey)]) }
    static func patch(from data: Data?) -> QSPatch { QSPatch(rootKey: data?.first.map(Int.init) ?? 60) }
}
enum StockCatalog { static func descriptor(for id: String) -> Int? { id == QuickSamplerStock.typeID ? 1 : nil } }
enum BuiltInApps {
    static func isAppAUv3(_ c: AUv3Component) -> Bool { c.name == "BreaKing" }
    static func builtIn(_ s: PluginSource) -> PluginSource? { if case .auv3(let c) = s, isAppAUv3(c) { return .internalModule(typeID: SequencerMigration.oldTypeID) }; return s }
    static func builtIn(_ slot: InstrumentSlot) -> InstrumentSlot { var s = slot; s.source = builtIn(slot.source) ?? slot.source; return s }
}
enum BuiltInAppsSelfTest {
    static func au(_ codes: String, _ name: String, _ maker: String) -> AUv3Component {
        let c = codes.split(separator: "/").map { s in s.unicodeScalars.reduce(UInt32(0)) { $0 << 8 | UInt32($1.value) } }
        return AUv3Component(type: c[0], subType: c[1], manufacturer: c[2], name: name, manufacturerName: maker)
    }
}
enum ProjectStore {
    static func isAvailable(_ id: String) -> Bool { StockCatalog.descriptor(for: id) != nil }
    static func available(_ slot: InstrumentSlot?) -> InstrumentSlot? {
        guard let typeID = slot?.source.internalTypeID else { return slot }
        return StockCatalog.descriptor(for: typeID) == nil ? nil : slot
    }
    static func migrate(_ project: Project) throws -> Project {
        var p = project
        p.migrateOldDrumMachines()
        for i in p.tracks.indices {
            p.tracks[i].instrument = available(p.tracks[i].instrument)
            for j in p.tracks[i].midiRack.slots.indices where p.tracks[i].midiRack.slots[j]?.source.internalTypeID == "danger.stepseq" { p.tracks[i].midiRack.slots[j] = nil }
        }
        p.migrateLanePatterns()
        return p
    }
}
SWIFT
} > "$work/stubs.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var passed = 0, failed: [String] = []
SequencerMigrationSelfTest.run { ok, msg in if ok { passed += 1 } else { failed.append(msg) } }
print("old drum machine songs: \(passed) passed, \(failed.count) failed (\(DrumKitLibrary.allKits.count) kits, \(DrumKitLibrary.patterns.count) patterns, \(DrumKitLibrary.oneShots.count) one-shots)")
for f in failed { print("  FAIL " + f) }
if !failed.isEmpty { exit(1) }
SWIFT
"$swiftc" -O "$work/stubs.swift" "$work/lanes.swift" "$work/kits.swift" "$work/main.swift" "$app/Model/BeatGrid.swift" \
  "$app/Model/SequencerMigration.swift" "$app/Tests/SequencerMigrationSelfTest.swift" -o "$work/run" 2> "$work/build.log" ||
  { cat "$work/build.log"; exit 1; }
"$work/run" 2> /dev/null
