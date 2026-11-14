// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Piano roll ghost notes
//
// Ghost notes are the notes of other MIDI regions drawn faintly behind the region being edited:
// the edited track's other regions and every other MIDI track. Each track's ghosts draw in that
// track's own colour so they can be told apart.
//
// Which tracks show is picked per track: two-finger tap or right-click the Ghost key in the piano
// roll header (every theme) for a menu with a Tracks drop-down, one checkbox per MIDI track, plus
// Show All / Show None. The menu stays open while boxes are ticked and unticked; Done closes it.
// A tap on the key still turns ghost notes on and off as a whole.
//
// The pick is saved with the project (`Project.ghostHiddenTrackIDs`). It stores the tracks that
// are HIDDEN, so a track added later shows its ghosts until it is switched off, and older
// projects (no list) show every track as before.

/// One ghost note in song beats, with the track it came from.
struct GhostNote: Equatable {
    var start: Double
    var end: Double
    var pitch: Int
    var trackID: UUID
    var color: TrackColor
}

enum GhostNotes {
    /// The tracks the Ghost menu lists: every MIDI track, in arrangement order.
    static func tracks(in project: Project) -> [Track] {
        project.tracks.filter { $0.kind == .midi }
    }

    /// The ghost notes to draw behind `regionID`: every MIDI region but that one, on tracks that
    /// are not hidden, clipped to each region's bounds. Only notes that overlap `window` (song
    /// beats) are returned, so a long song costs only what is on screen.
    static func notes(in project: Project, editing regionID: UUID?,
                      window: ClosedRange<Double>? = nil) -> [GhostNote] {
        notes(in: project, editing: regionID.map { Set([$0]) } ?? Set<UUID>(), window: window)
    }

    /// The same for several clips edited at once (Model/RollJoin.swift): none of them ghosts.
    static func notes(in project: Project, editing regionIDs: Set<UUID>,
                      window: ClosedRange<Double>? = nil) -> [GhostNote] {
        var out: [GhostNote] = []
        let hidden = project.ghostHiddenTrackIDs
        for t in project.tracks where t.kind == .midi && !hidden.contains(t.id) {
            for r in t.regions where r.kind == .midi && !regionIDs.contains(r.id) {
                let rEnd = r.startBeats + r.lengthBeats
                if let window, rEnd < window.lowerBound || r.startBeats > window.upperBound { continue }
                for n in r.playbackNotes {
                    let s = r.startBeats + n.startBeats - r.offsetBeats
                    guard s >= r.startBeats, s < rEnd else { continue }
                    let e = min(r.startBeats + n.startBeats + n.lengthBeats - r.offsetBeats, rEnd)
                    if let window, e < window.lowerBound || s > window.upperBound { continue }
                    out.append(GhostNote(start: s, end: e, pitch: n.pitch, trackID: t.id, color: t.color))
                }
            }
        }
        return out
    }
}

/// The Ghost menu's track list (Editors/GhostTracksMenu.swift): rows are 44 pt; up to
/// `visibleRows` tracks show in full, a longer list scrolls inside a box six and a half rows tall
/// (the half row shows there is more) so Done below it always stays in reach.
enum GhostPicker {
    static let rowHeight: Double = 44
    static let visibleRows = 6

    /// Height of the scrolling box for `count` tracks, or nil when the whole list fits.
    static func scrollHeight(tracks count: Int) -> Double? {
        count > visibleRows ? (Double(visibleRows) + 0.5) * rowHeight : nil
    }

    /// The drop-down's title line, e.g. "3 of 5 tracks shown".
    static func summary(shown: Int, of total: Int) -> String {
        "\(shown) of \(total) \(total == 1 ? "track" : "tracks") shown"
    }
}

extension Project {
    /// Does the piano roll show this track's notes as ghosts?
    func ghostShown(_ trackID: UUID) -> Bool { !ghostHiddenTrackIDs.contains(trackID) }

    /// Show or hide one track's ghost notes. Ids of tracks no longer in the project are dropped.
    mutating func setGhost(_ trackID: UUID, shown: Bool) {
        if shown { ghostHiddenTrackIDs.remove(trackID) } else { ghostHiddenTrackIDs.insert(trackID) }
        pruneGhostIDs()
    }

    /// Show All (`true`) or Show None (`false`) in the Ghost menu.
    mutating func setAllGhosts(shown: Bool) {
        ghostHiddenTrackIDs = shown ? [] : Set(GhostNotes.tracks(in: self).map(\.id))
    }

    /// How many of the listed tracks show their ghosts (the menu's "n of m" line).
    var ghostShownCount: Int { GhostNotes.tracks(in: self).filter { ghostShown($0.id) }.count }

    private mutating func pruneGhostIDs() {
        let ids = Set(tracks.map(\.id))
        ghostHiddenTrackIDs = ghostHiddenTrackIDs.filter { ids.contains($0) }
    }
}
