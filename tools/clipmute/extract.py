import pathlib
import sys
source = pathlib.Path(sys.argv[1]).read_text()
start = source.index('    func setRegionMuted(')
end = source.index('    func setRegionColor(', start)
print('''import Foundation
struct Region: Equatable { var id = UUID(); var muted = false }
struct Track: Equatable {
 var id = UUID(); var regions: [Region]
 func region(_ id: UUID) -> Region? { regions.first { $0.id == id } }
}
struct Project: Equatable {
 var tracks: [Track]
 func track(_ id: UUID) -> Track? { tracks.first { $0.id == id } }
 mutating func update(_ id: UUID, _ body: (inout Track) -> Void) {
  if let i = tracks.firstIndex(where: { $0.id == id }) { body(&tracks[i]) }
 }
}
final class Session {
 var project: Project
 var selectedRegionIDs = Set<UUID>()
 var selectedRegionID: UUID?
 var history: [(String, Project)] = []
 init(_ project: Project) { self.project = project }
 func edit(_ label: String, _ body: (inout Project) -> Void) {
  history.append((label, project)); body(&project)
 }
 func flash(_ text: String) {}
''')
print(source[start:end])
print('''}
func check(_ value: Bool, _ message: String) {
 if !value { fatalError(message) }; print("PASS: " + message)
}
let midi = Track(regions: [Region(), Region()]), audio = Track(regions: [Region()])
let initial = Project(tracks: [midi, audio])
let s = Session(initial)
s.selectedRegionIDs = Set((midi.regions + audio.regions).map(\\.id))
s.setRegionMuted(audio.regions[0].id, trackID: audio.id, true)
check(s.project.tracks.allSatisfy { $0.regions.allSatisfy(\\.muted) }, "mixed-track selection mutes together")
check(s.history.count == 1 && s.history[0].0 == "Mute Regions", "selection mute is one undo transaction")
s.project = s.history.removeLast().1
check(s.project == initial, "undo snapshot restores all selected clips")
s.setRegionMuted(midi.regions[0].id, trackID: midi.id, true)
check(s.project.tracks.allSatisfy { $0.regions.allSatisfy(\\.muted) }, "inspector entry point affects selection")
s.toggleMuteSelectedRegions()
check(s.project == initial, "all-muted selection toggles back")
s.selectedRegionIDs = [midi.regions[1].id]
s.setRegionMuted(audio.regions[0].id, trackID: audio.id, true)
check(s.project.tracks[1].regions[0].muted && !s.project.tracks[0].regions[1].muted, "unselected target leaves selection alone")
let before = s.project, steps = s.history.count
s.setRegionMuted(audio.regions[0].id, trackID: midi.id, false)
check(s.project == before && s.history.count == steps, "stale track target creates no edit")
''')
