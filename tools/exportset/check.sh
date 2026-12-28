#!/bin/sh
# Export Mix's stems, mix versions and extra formats on Linux (no Xcode): compiles the real
# Model/ExportSet.swift and Model/MixGroups.swift (snapshots) against stand-ins for the song's
# channels and runs R EXPORT SET (ExportSetSelfTest): which tracks get a stem, what each stem's
# render mutes and leaves alone, one mix per snapshot with it recalled, formats without repeats,
# safe file names. Then checks the wiring: the window offers the three, EXPORT takes the set,
# every render goes through the engine's bounce with its own project and the live one put back.
# Also R PROJECT PACKAGE (Model/ProjectPackage.swift): a package holds the files the song and its
# plug-ins name and no others; importing one never writes over a sound already on the iPad; and
# Collect and Save / Export Project Package… are wired.
# Usage: tools/exportset/check.sh [path/to/swiftc]
set -e
here=$(cd "$(dirname "$0")" && pwd)
app="$here/../../DAWBREAKER.swiftpm"
swiftc=${1:-${SWIFTC:-swiftc}}
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
{
  echo "import Foundation"
  awk '/^enum TrackColor/,/^}/' "$app/Model/Project.swift"
  awk '/^enum TrackStackKind/,/^}/' "$app/Model/TrackStacks.swift"
  cat <<'SWIFT'
enum TrackKind: Codable { case audio, midi, bus, master }
enum RegionKind: String, Codable { case midi, audio }
struct Region: Equatable {
    var kind: RegionKind; var name: String; var startBeats: Double; var lengthBeats: Double
}
enum DubFormat: String, CaseIterable, Codable { case wav, mp3, aiff, caf, flac, alac, aac, m4a, mp4a, m4r, m4b }
struct RackSlot: Equatable { var bypassed = false }
struct Rack: Equatable { var slots: [RackSlot?] = [] }
struct Track: Equatable {
    var id = UUID(); var name: String; var kind: TrackKind; var color: TrackColor = .amber
    var faderDecibels = 0.0; var pan = 0.0; var stereoWidth = 1.0; var inputTrimDecibels = 0.0
    var mute = false; var solo = false; var recordArmed = false
    var sendLevels: [Double] = [0, 0, 0]; var rack = Rack()
    var regions: [Region] = []; var frozenClipID: UUID? = nil
    var stackKind: TrackStackKind? = nil; var stackParentID: UUID? = nil
    init(name: String, kind: TrackKind) { self.name = name; self.kind = kind }
}
struct Project: Equatable {
    var name = "Untitled"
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
let f = ExportSetSelfTest.failures()
for x in f { print("FAIL R EXPORT SET: \(x)") }
print(f.isEmpty ? "ok   R EXPORT SET: stems, mix versions, formats and file names" : "R EXPORT SET: \(f.count) failed")
let g = ProjectPackageSelfTest.failures()
for x in g { print("FAIL R PROJECT PACKAGE: \(x)") }
print(g.isEmpty ? "ok   R PROJECT PACKAGE: packed files, import never overwrites, safe names" : "R PROJECT PACKAGE: \(g.count) failed")
exit(f.isEmpty && g.isEmpty ? 0 : 1)
SWIFT
"$swiftc" -swift-version 5 -module-name ExportSetCheck -o "$work/check" "$work/stubs.swift" "$work/main.swift" \
  "$app/Model/ExportSet.swift" "$app/Model/MixGroups.swift" "$app/Model/ProjectPackage.swift" "$app/Model/InputPath.swift" 2>&1 | grep -v warning: | grep -B1 -A3 error: && exit 1
"$work/check"

fail=0
rule() { if grep -qF -- "$2" "$app/$1"; then echo "ok   $3"; else echo "FAIL $3 ($1)"; fail=1; fi; }
rule UI/ExportMixWindow.swift 'alsoExportSection' "the Export Mix window has Also Export"
rule UI/ExportMixWindow.swift 'session.exportSet(options, app.exportSet)' "EXPORT takes the set when anything is ticked"
rule UI/ExportMixWindow.swift 'title: "Stems"' "Stems switch"
rule UI/ExportMixWindow.swift 'title: "Mix Versions"' "Mix Versions switch"
rule UI/ExportMixWindow.swift 'title: "More Formats"' "More Formats menu"
rule Model/Session+ExportSet.swift 'engine.bounce(to: wav, frames: run.frames, using: render.project, restore: run.live,' "each render bounces its own project and puts the live one back"
rule Model/Session+ExportSet.swift 'for format in run.formats {' "each render is written in every chosen format"
rule Model/Session+ExportSet.swift 'cancellable: true' "the set can be cancelled"
rule Engine/AudioEngine.swift 'using: renderProject, restore: liveProject, progress: progress, completion: completion)' "the engine's bounce renders a given project"
rule Model/Settings.swift '@Published var exportSet: ExportSetOptions' "the choices are kept on this iPad"
rule UI/ShellBars.swift 'Button("Collect and Save") { session.collectAndSave() }' "the project menu has Collect and Save"
rule UI/ShellBars.swift 'Button("Export Project Package…") { session.exportProjectPackage() }' "the project menu has Export Project Package…"
rule Model/Session+SampleReference.swift 'copyIntoProject(clips, label: "Collect and Save")' "Collect and Save copies every referenced sound in, one undo step"
rule Model/ProjectStore.swift 'importPackageAudio(beside: source, references: references)' "importing a package brings its sounds"
rule UI/ProjectsView.swift '.json, .folder]' "All Projects › Import takes a package folder"
[ $fail = 0 ] && echo "exportset: all checks passed" || exit 1
