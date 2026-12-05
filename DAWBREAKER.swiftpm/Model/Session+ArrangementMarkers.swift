// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

extension Session {
    func addArrangementMarker(at beat: Double) {
        guard beat.isFinite, beat >= 0, beat < project.songEndBeats,
              project.arrangementMarkers.count < ArrangementMarker.maximumCount else { return }
        let bar = Int(beat / Double(project.timeSignature.beatsPerBar)) + 1
        let marker = ArrangementMarker(beat: beat, name: "BAR \(bar)")
        edit("Add Marker") { project in
            project.arrangementMarkers.append(marker)
            project.arrangementMarkers.sort { $0.beat < $1.beat }
        }
    }

    func renameArrangementMarker(_ id: UUID, to name: String) {
        let title = String(name.prefix(64)).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, project.arrangementMarkers.contains(where: { $0.id == id }) else { return }
        edit("Rename Marker") { project in
            guard let i = project.arrangementMarkers.firstIndex(where: { $0.id == id }) else { return }
            project.arrangementMarkers[i].name = title
        }
    }

    func removeArrangementMarker(_ id: UUID) {
        guard project.arrangementMarkers.contains(where: { $0.id == id }) else { return }
        edit("Remove Marker") { $0.arrangementMarkers.removeAll { $0.id == id } }
    }
}
