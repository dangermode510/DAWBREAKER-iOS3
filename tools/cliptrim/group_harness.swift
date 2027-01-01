// Portable scaffold for the real RegionSelection group trim entry points and the same
// session regressions run in the app. No audio graph or UIKit on this Linux harness.
import Foundation

enum TrackKind: Equatable { case midi, audio }
struct Track: Equatable {
    var name: String
    var kind: TrackKind
    let id = UUID()
    var regions: [Region] = []
    func region(_ id: UUID) -> Region? { regions.first { $0.id == id } }
    mutating func update(region id: UUID, _ change: (inout Region) -> Void) {
        if let i = regions.firstIndex(where: { $0.id == id }) { change(&regions[i]) }
    }
}
struct TimeSignature: Equatable { var beatsPerBar = 4 }
struct Project: Equatable {
    var lengthBars = 128
    var timeSignature = TimeSignature()
    var tracks: [Track] = []
    func track(_ id: UUID) -> Track? { tracks.first { $0.id == id } }
    mutating func update(_ id: UUID, _ change: (inout Track) -> Void) {
        if let i = tracks.firstIndex(where: { $0.id == id }) { change(&tracks[i]) }
    }
}
final class AudioEngine {}
struct ProjectStore { var root: URL }
enum SnapValue { case beat }
enum SelfTest {}
final class HarnessHistory {
    private var past: [Project] = [], future: [Project] = []
    var undoCount: Int { past.count }
    func push(_ p: Project) { past.append(p); future.removeAll() }
    func undo(_ current: Project) -> Project? {
        guard let p = past.popLast() else { return nil }
        future.append(current); return p
    }
    func redo(_ current: Project) -> Project? {
        guard let p = future.popLast() else { return nil }
        past.append(current); return p
    }
}

@MainActor final class Session {
    var project = Project()
    var liveEditBase: Project? = nil
    let history = HarnessHistory()
    var selectedRegionID: UUID? = nil
    var selectedRegionIDs: Set<UUID> = []
    var dragEditMode: DragEditMode = .grid
    var arrangeSnap: SnapValue = .beat
    init(engine: AudioEngine, store: ProjectStore) {}
    func dragBeat(_ beat: Double) -> Double { dragEditMode.land(beat) { $0.rounded() } }

    func liveEdit(_ change: (inout Project) -> Void) {
        if liveEditBase == nil { liveEditBase = project }
        change(&project)
    }
    func edit(_ label: String, _ change: (inout Project) -> Void) {
        let base = liveEditBase ?? project
        liveEditBase = nil
        change(&project)
        if project != base { history.push(base) }
    }
    func cancelLiveEdit() {
        if let base = liveEditBase { project = base }
        liveEditBase = nil
    }
    func undo() { if let p = history.undo(project) { project = p } }
    func redo() { if let p = history.redo(project) { project = p } }
}
