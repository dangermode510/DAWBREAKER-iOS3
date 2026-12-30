#!/bin/sh
# Real ProjectStore patch disk methods and InputPath on Linux. Apple plug-in
# availability adapters are fixtures; the native Session test covers actual DSP.
set -eu
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
cat > "$work/fixtures.swift" <<'SWIFT'
import Foundation
enum TrackKind: String, Codable { case audio, midi, bus, master }
struct InstrumentSlot: Codable { var type = "instrument" }
struct MidiRack: Codable { var slots = [Int]() }
struct Rack: Codable { var slots = [Int?]() }
struct ChannelStripSetting: Codable {
    var name: String
    var sourceKind: TrackKind? = nil
    var instrument: InstrumentSlot? = nil
    var midiRack = MidiRack()
    var rack = Rack()
    var payload = [Double]()
}
enum BuiltInApps {
    static func builtIn(_ value: InstrumentSlot) -> InstrumentSlot { value }
    static func builtIn(_ rack: inout Rack) {}
}
enum RetiredModules { static func replaced(_ slots: [Int?]) -> [Int?] { slots } }
extension ImportLimits {
    static func refusal(_ url: URL, kind: Kind) -> String? {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return refusal(name: url.lastPathComponent, bytes: (attrs?[.size] as? NSNumber)?.int64Value, kind: kind)
    }
}
SWIFT
{
    echo 'import Foundation'
    echo 'final class ProjectStore {'
    echo 'let patchesFolder: URL; init(root: URL) { patchesFolder = root }'
    echo 'private static var encoder: JSONEncoder { JSONEncoder() }; private static var decoder: JSONDecoder { JSONDecoder() }'
    echo 'static func available(_ v: InstrumentSlot?) -> InstrumentSlot? { v }; static func droppingRemoved(_ slots: inout [Int?]) {}'
    awk '/^    private static func samePhysicalFile/{p=1} p{print} p && /^    }/{exit}' "$app/Model/ProjectStore.swift"
    awk '/^    private func patchURL/{p=1} /^    \/\/\/ The file behind a saved patch/{p=0} p' "$app/Model/ProjectStore.swift"
    awk '/^    func savePatch\(/{p=1} /^    \/\/ MARK: Track stack patches/{p=0} p' "$app/Model/ProjectStore.swift"
    awk '/^    private func writeData\(/{p=1} p{print} p && /^    }/{exit}' "$app/Model/ProjectStore.swift"
    echo '}'
} > "$work/store.swift"
cat > "$work/main.swift" <<'SWIFT'
import Foundation
var checks = 0
func check(_ good: @autoclosure () -> Bool, _ name: String) {
    checks += 1
    if !good() { fatalError(name) }
}
func refused(_ body: () throws -> Void) -> Bool { do { try body(); return false } catch { return true } }
let fm = FileManager.default
let root = fm.temporaryDirectory.appendingPathComponent("DAWBREAKER-PatchDisk-" + UUID().uuidString, isDirectory: true)
defer { try? fm.removeItem(at: root) }
let real = root.appendingPathComponent("real", isDirectory: true)
let folder = real.appendingPathComponent("Patches", isDirectory: true)
let store = ProjectStore(root: folder)
var patch = ChannelStripSetting(name: "Vox / Lead: A", sourceKind: .audio, instrument: nil, payload: [0.42, 7.25])
try store.savePatch(patch) // creates missing folder
check(store.listPatches().first?.name == patch.name && store.listPatches().first?.payload == patch.payload, "saved patch is visible and exact")
let alias = root.appendingPathComponent("alias")
try fm.createSymbolicLink(at: alias, withDestinationURL: real)
let aliased = ProjectStore(root: alias.appendingPathComponent("Patches", isDirectory: true))
check(aliased.listPatches().first?.name == patch.name, "enumeration via filesystem alias retains name")
patch.payload = [0.99]
try aliased.savePatch(patch)
check(store.listPatches().first?.payload == [0.99], "same display name overwrites atomically")
var collision = patch; collision.name = "Vox - Lead- A"; collision.payload = [-1]
check(refused { try store.savePatch(collision) } && store.listPatches().first?.payload == [0.99], "sanitized collision does not destroy original")
try aliased.renamePatch(patch, to: "Lead")
check(store.listPatches().map(\.name) == ["Lead"], "rename changes file and catalog")
var bad = patch; bad.name = "invalid\\name"
check(refused { try store.savePatch(bad) }, "invalid name refused")
let symlink = folder.appendingPathComponent("External.dbpatch")
let external = root.appendingPathComponent("outside")
try Data("unrelated".utf8).write(to: external)
try fm.createSymbolicLink(at: symlink, withDestinationURL: external)
bad.name = "External"; check(refused { try store.savePatch(bad) }, "symlink refused")
check(store.listPatches().map(\.name) == ["Lead"], "symlink not listed")
let malformed = folder.appendingPathComponent("Corrupt.dbpatch")
try Data("not json".utf8).write(to: malformed)
bad.name = "Corrupt"; check(refused { try store.savePatch(bad) }, "unreadable patch preserved")
check(store.listPatches().map(\.name) == ["Lead"], "corrupt files not returned")
var legacy = ChannelStripSetting(name: "Legacy", payload: [123])
try JSONEncoder().encode(legacy).write(to: folder.appendingPathComponent("Legacy.dbpatch"))
check(store.listPatches().first(where: { $0.name == "Legacy" })?.sourceKind == .audio, "legacy audio classification")
legacy = ChannelStripSetting(name: "Old instrument", instrument: InstrumentSlot())
try JSONEncoder().encode(legacy).write(to: folder.appendingPathComponent("Old instrument.dbpatch"))
check(store.listPatches().first(where: { $0.name == "Old instrument" })?.sourceKind == .midi, "legacy instrument classification")
check(store.deletePatch(named: "Lead") && !store.listPatches().contains { $0.name == "Lead" }, "verified delete")
check(PatchDefaults.renamed(PatchDefaults.user("Lead"), from: "Lead", to: "New") == PatchDefaults.user("New"), "default rename")
check(PatchDefaults.deleted(PatchDefaults.user("Lead"), name: "Lead").isEmpty, "default delete")
print("Audio patch persistence: \(checks) checks passed")
SWIFT
swiftc -O "$app/Model/InputPath.swift" "$app/Model/ImportLimits.swift" "$app/Model/AudioTrackInput.swift" "$work/fixtures.swift" "$work/store.swift" "$work/main.swift" -o "$work/patches"
"$work/patches"
swiftc -frontend -parse "$app/Model/ChannelStripActions.swift" "$app/Model/Session+PatchDefaults.swift" "$app/Model/Session+NewTracks.swift" "$app/UI/LibraryPages.swift" "$app/UI/TracksAreaView.swift" "$app/UI/TracksMenus.swift" "$app/UI/MixerStripParts.swift" "$app/UI/NewTrackPanel.swift" "$app/Tests/AudioTrackSessionSelfTest.swift"
grep -Fq 'Label(isDefault ? "Clear Default" : "Save as Default"' "$app/UI/LibraryPages.swift"
grep -Fq 'NewTrackOptions.loadForCreation()' "$app/UI/NewTrackPanel.swift"
grep -Fq 'saveAudioPatchAsDefault' "$app/UI/TracksAreaView.swift"
grep -Fq 'saveAudioPatchAsDefault' "$app/UI/MixerStripParts.swift"
