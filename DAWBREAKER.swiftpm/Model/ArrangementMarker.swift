// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

/// A named point on the song timeline. Markers are project edits, not transport state.
struct ArrangementMarker: Codable, Equatable, Identifiable {
    var id = UUID()
    var beat: Double
    var name: String

    static let maximumCount = 256

    static func recalled(_ saved: [ArrangementMarker], songEnd: Double) -> [ArrangementMarker] {
        guard songEnd.isFinite, songEnd > 0 else { return [] }
        var ids = Set<UUID>()
        return saved.compactMap { marker -> ArrangementMarker? in
            guard ids.count < maximumCount, marker.beat.isFinite,
                  marker.beat >= 0, marker.beat < songEnd,
                  ids.insert(marker.id).inserted else { return nil }
            var clean = marker
            let title = String(marker.name.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
            clean.name = title.isEmpty ? "MARKER" : title
            return clean
        }.sorted { $0.beat == $1.beat ? $0.id.uuidString < $1.id.uuidString : $0.beat < $1.beat }
    }
}

/// Two equal-length sections named by their starting markers. Only these intervals exchange
/// places; no later clip or the song end shifts. The half-open boundary belongs to the next
/// section, which keeps adjacent markers and automation points unambiguous.
struct ArrangementSectionSwap {
    let first: Range<Double>
    let second: Range<Double>

    init?(source: UUID, destination: UUID, markers: [ArrangementMarker], songEnd: Double) {
        guard source != destination, songEnd.isFinite, songEnd > 0 else { return nil }
        let ordered = markers.sorted { $0.beat == $1.beat ? $0.id.uuidString < $1.id.uuidString : $0.beat < $1.beat }
        func interval(_ id: UUID) -> Range<Double>? {
            guard let i = ordered.firstIndex(where: { $0.id == id }) else { return nil }
            let start = ordered[i].beat
            let end = i + 1 < ordered.count ? ordered[i + 1].beat : songEnd
            guard start.isFinite, end.isFinite, start >= 0, end <= songEnd, end > start else { return nil }
            return start..<end
        }
        guard let a = interval(source), let b = interval(destination),
              abs((a.upperBound - a.lowerBound) - (b.upperBound - b.lowerBound)) < 1e-7 else { return nil }
        first = a.lowerBound < b.lowerBound ? a : b
        second = a.lowerBound < b.lowerBound ? b : a
        guard first.upperBound <= second.lowerBound else { return nil }
    }

    func moved(_ beat: Double) -> Double {
        if first.contains(beat) { return beat + second.lowerBound - first.lowerBound }
        if second.contains(beat) { return beat + first.lowerBound - second.lowerBound }
        return beat
    }

    var edges: [Double] { [first.lowerBound, first.upperBound, second.lowerBound, second.upperBound] }
}

extension ArrangementSectionSwap: SectionRearrangement {
    var parts: [Range<Double>] { [first, second] }
}

/// A rearrangement of marker sections: the stretches of song that move (`parts`, each moving as
/// one block), where every beat inside them goes (`moved`), and where clips are cut first
/// (`edges`). Nothing outside the parts moves; the song end stays.
protocol SectionRearrangement {
    var parts: [Range<Double>] { get }
    var edges: [Double] { get }
    func moved(_ beat: Double) -> Double
}

/// One section (named by its marker) moved to start where another marker's section starts, or
/// to end at the song end. Sections of any length: the sections between slide over by its
/// length, so the stretch from the earlier of the two places to the later is rotated and
/// nothing outside it moves.
struct ArrangementSectionMove: SectionRearrangement {
    /// The section that moves.
    let section: Range<Double>
    /// Where it goes: its new start (moving earlier) or its new end (moving later).
    let destination: Double

    /// `before` nil = to the song end.
    init?(source: UUID, before target: UUID?, markers: [ArrangementMarker], songEnd: Double) {
        guard songEnd.isFinite, songEnd > 0, source != target else { return nil }
        let ordered = markers.sorted { $0.beat == $1.beat ? $0.id.uuidString < $1.id.uuidString : $0.beat < $1.beat }
        guard let i = ordered.firstIndex(where: { $0.id == source }) else { return nil }
        let start = ordered[i].beat
        let end = i + 1 < ordered.count ? ordered[i + 1].beat : songEnd
        guard start.isFinite, end.isFinite, start >= 0, end <= songEnd, end > start else { return nil }
        let d: Double
        if let target {
            guard let t = ordered.first(where: { $0.id == target }), t.beat.isFinite, t.beat >= 0, t.beat <= songEnd else { return nil }
            d = t.beat
        } else {
            d = songEnd
        }
        // Already there: before its own next marker, or at its own start.
        guard d < start - 1e-9 || d > end + 1e-9 else { return nil }
        section = start..<end
        destination = d
    }

    private var later: Bool { destination > section.upperBound }
    private var length: Double { section.upperBound - section.lowerBound }

    /// The sections the moving one passes over.
    var between: Range<Double> { later ? section.upperBound..<destination : destination..<section.lowerBound }
    var parts: [Range<Double>] { [section, between] }
    var edges: [Double] { [section.lowerBound, section.upperBound, destination] }

    func moved(_ beat: Double) -> Double {
        if section.contains(beat) { return later ? beat + destination - section.upperBound : beat - (section.lowerBound - destination) }
        if between.contains(beat) { return later ? beat - length : beat + length }
        return beat
    }
}
