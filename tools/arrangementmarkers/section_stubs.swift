import Foundation

// Minimal signatures of the real Region, Track and AutomationLane for compiling the actual
// ArrangementSectionSwap extension on Linux. In-app R SECTIONS covers these types together.
struct Region {
    static let minimumPieceBeats = 1.0 / 128
    var id = UUID()
    var name: String
    var startBeats: Double
    var lengthBeats: Double
    var offsetBeats = 0.0
    var endBeats: Double { startBeats + lengthBeats }
}
struct AutomationPoint {
    var id = UUID()
    var beat: Double
    var value: Double
}
struct AutomationLane {
    var points: [AutomationPoint]
    func value(atBeat beat: Double) -> Double? {
        let ordered = points.sorted { $0.beat < $1.beat }
        guard let first = ordered.first else { return nil }
        if beat <= first.beat { return first.value }
        for i in 1..<ordered.count where beat <= ordered[i].beat {
            let a = ordered[i - 1], b = ordered[i]
            return a.value + (b.value - a.value) * (beat - a.beat) / (b.beat - a.beat)
        }
        return ordered.last?.value
    }
}
struct Track {
    var regions: [Region] = []
    var automation: [AutomationLane] = []
    mutating func split(at beat: Double) {
        guard let i = regions.firstIndex(where: { $0.startBeats < beat && $0.endBeats > beat }) else { return }
        let cut = beat - regions[i].startBeats
        guard cut >= Region.minimumPieceBeats, regions[i].lengthBeats - cut >= Region.minimumPieceBeats else { return }
        var right = regions[i]
        regions[i].lengthBeats = cut
        right.id = UUID()
        right.startBeats = beat
        right.offsetBeats += cut
        right.lengthBeats -= cut
        regions.append(right)
    }
}
