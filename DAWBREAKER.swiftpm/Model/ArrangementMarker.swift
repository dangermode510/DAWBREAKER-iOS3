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
