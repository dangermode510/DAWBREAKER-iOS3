// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Track focus, Select mode, track search, Select Track (track selection)
//
//   Focus            the selected track the Inspector, the plug-in window and the editors act on
//                    (`Session.selectedChannelID`). With several tracks selected the FIRST one
//                    picked keeps the focus: a Shift range keeps it on the track it started from,
//                    Select mode keeps it on the first track tapped. Headers and mixer strips draw
//                    the focused track brighter than the other selected ones.
//   New tracks       a new audio / MIDI / instrument track is selected and focused on its own and
//                    scrolled into view in the Tracks area and the open mixer.
//   Select mode      the Select key in the Tracks area's function buttons: while it is lit, a tap
//                    on a header (or mixer strip) adds that track to the selection or takes it
//                    out, and a tap on a region does the same for regions.
//   Track search     the magnifying glass above the track headers: type a name or a number, tap
//                    a result (or Return for the first): that track alone is selected (with its
//                    regions), a collapsed stack holding it opens, and the Tracks area and the
//                    mixer scroll so it is in view.
//   Header scroll    while the open windows have shrunk the Tracks area (TracksAreaFit not
//                    full), a two-finger swipe up or down over the track headers (on the glass
//                    or a trackpad) moves the focus one track instead of scrolling: one touch,
//                    one track, however far the fingers go; the next track needs a new touch.
//                    It stops at the first and last. With the headers at full height the same
//                    fingers scroll the rows up and down like the lanes. The lanes always keep
//                    their ordinary scroll. The new track's windows come up in place of the
//                    last one's (Model/TrackWindows.swift).
//   Select Track     when the Tracks area shows only one track (a dock such as the mixer fills
//                    most of the screen), tapping that track's icon lists every track instead of
//                    the track menu; the pick is selected and shown in that one row.
//
// The rules below are pure (tools/trackfocus/check.sh runs them on Linux); the Session side is
// in Model/Session+TrackFocus.swift.

/// Track search: by number (exact first, then numbers that start with what was typed) or by name
/// (names that start with it first, then names that contain it, case and accents ignored).
enum TrackSearch {
    struct Row: Equatable {
        let id: UUID
        let number: Int
        let name: String
    }

    static func matches(_ query: String, in rows: [Row]) -> [UUID] {
        let q = fold(query)
        guard !q.isEmpty else { return rows.map(\.id) }
        var exact: [UUID] = [], numberStart: [UUID] = [], nameStart: [UUID] = [], nameIn: [UUID] = []
        let digits = q.allSatisfy { $0 >= 48 && $0 <= 57 }
        for r in rows {
            if digits {
                let n = Array(String(r.number).utf8)
                if n == q { exact.append(r.id); continue }
                if n.starts(with: q) { numberStart.append(r.id); continue }
            }
            let name = fold(r.name)
            if name.starts(with: q) { nameStart.append(r.id) }
            else if contains(name, q) { nameIn.append(r.id) }
        }
        return exact + numberStart + nameStart + nameIn
    }

    /// Bytes to compare: trimmed, lower case, accents taken off. Pure Swift for ASCII and
    /// Latin-1 letters (Foundation's folding only for anything rarer), so a keystroke on a
    /// 1,000-track project stays well inside a frame.
    private static func fold(_ s: String) -> [UInt8] {
        var b: [UInt8] = []
        b.reserveCapacity(s.utf8.count)
        for u in s.unicodeScalars {
            let v = u.value
            if v < 128 { b.append(v >= 65 && v <= 90 ? UInt8(v + 32) : UInt8(v)) }
            else if v >= 0xC0 && v <= 0xFF { b.append(contentsOf: latin1[Int(v - 0xC0)].utf8) }
            else { b.append(contentsOf: String(u).folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).utf8) }
        }
        while let l = b.last, l == 32 || l == 9 { b.removeLast() }
        let lead = b.prefix { $0 == 32 || $0 == 9 }.count
        if lead > 0 { b.removeFirst(lead) }
        return b
    }

    /// U+00C0 … U+00FF without accents, lower case.
    private static let latin1: [String] = [
        "a", "a", "a", "a", "a", "a", "ae", "c", "e", "e", "e", "e", "i", "i", "i", "i",
        "d", "n", "o", "o", "o", "o", "o", "\u{D7}", "o", "u", "u", "u", "u", "y", "th", "ss",
        "a", "a", "a", "a", "a", "a", "ae", "c", "e", "e", "e", "e", "i", "i", "i", "i",
        "d", "n", "o", "o", "o", "o", "o", "\u{F7}", "o", "u", "u", "u", "u", "y", "th", "y"]

    private static func contains(_ hay: [UInt8], _ needle: [UInt8]) -> Bool {
        guard needle.count <= hay.count else { return false }
        for i in 0...(hay.count - needle.count) where hay[i] == needle[0] {
            if hay[i..<(i + needle.count)].elementsEqual(needle) { return true }
        }
        return false
    }
}

/// Where the Tracks area's rows sit: each row's height in order (lane, the 2 pt gap and its
/// automation lane), the scroll (points from the top of the first row) and the height of the
/// part that shows rows (the area under the ruler).
struct TrackRows: Equatable {
    var heights: [Double]
    var view: Double

    var total: Double { heights.reduce(0, +) }
    func top(_ index: Int) -> Double { heights.prefix(index).reduce(0, +) }

    /// The furthest the rows scroll: the last row stays 40 pt up from the bottom.
    var maxScroll: Double { max(0, total - view + 40) }

    func clamped(_ y: Double) -> Double { min(max(0, y), maxScroll) }

    /// The rows at least half in view at scroll `y`.
    func shown(at y: Double) -> [Int] {
        var out: [Int] = []
        var top = 0.0
        for (i, h) in heights.enumerated() {
            let seen = min(top + h, y + view) - max(top, y)
            if h > 0 && seen >= h / 2 { out.append(i) }
            top += h
        }
        return out
    }

    /// Only one track fits on screen (with more than one in the project): its icon opens the
    /// Select Track menu.
    func showsSingle(at y: Double) -> Bool {
        guard heights.count > 1, view > 0 else { return false }
        return shown(at: y).count <= 1
    }

    /// The scroll that brings row `index` into view, moving as little as possible; nil when it is
    /// in view already. A row that cannot fit (or a view of one row) goes to the top.
    func reveal(_ index: Int, from y: Double) -> Double? {
        guard heights.indices.contains(index), view > 0 else { return nil }
        let top = top(index), bottom = top + heights[index]
        let next: Double
        if showsSingle(at: y) || heights[index] >= view { next = top }
        else if top < y { next = top }
        else if bottom > y + view { next = bottom - view }
        else { return nil }
        let c = clamped(next)
        return abs(c - y) < 0.5 ? nil : c
    }
}

/// Select mode taps: a tap adds the track to the selection or takes it out. The focus stays on
/// the first track picked; taking the focused track out moves the focus to the first one left
/// (in track order). The last selected track can't be taken out (one track is always selected).
enum TrackSelectToggle {
    static func tap(_ id: UUID, selected: Set<UUID>, focus: UUID?, order: [UUID]) -> (selected: Set<UUID>, focus: UUID?) {
        var set = selected
        if set.isEmpty, let f = focus { set = [f] }
        if set.contains(id) {
            guard set.count > 1 else { return (set, id) }
            set.remove(id)
            let f = focus.flatMap { set.contains($0) ? $0 : nil } ?? order.first { set.contains($0) }
            return (set, f)
        }
        set.insert(id)
        return (set, focus.flatMap { set.contains($0) ? $0 : nil } ?? id)
    }
}

/// Use the previous order, searching below the bottommost deleted row first,
/// then back above it. Do not focus a hidden child of a collapsed stack.
enum TrackDeletionFocus {
    static func resolve(previous: [UUID], removed: Set<UUID>, visible: Set<UUID>) -> UUID? {
        guard let bottom = previous.lastIndex(where: { removed.contains($0) }) else { return nil }
        return previous.dropFirst(bottom + 1).first { visible.contains($0) && !removed.contains($0) }
            ?? previous.prefix(bottom).reversed().first { visible.contains($0) && !removed.contains($0) }
    }
}

/// Two fingers up / down over the shrunk track headers: one touch moves the focus one track,
/// never more. Once the fingers have travelled `step` points the step is taken and the rest of
/// that touch is ignored; the next track needs a new touch. Fingers going up bring the track
/// below, down the one above, the way the rows would scroll. Going back and forth inside a step
/// moves nothing.
struct HeaderFocusScroll: Equatable {
    /// Points of travel before the touch takes its step: a short flick is enough.
    static let step = 30.0
    /// A mouse wheel: every notch is a scroll of its own, so any travel takes the step (one
    /// notch, one track; a notch can be shorter than `step`, and then the wheel did nothing).
    static let wheelStep = 0.5
    private var travel = 0.0
    private var need = HeaderFocusScroll.step
    /// This touch has taken its step.
    private var stepped = false

    /// Fingers down or lifted, or a wheel notch (`wheel`): a new touch starts from nothing.
    mutating func reset(wheel: Bool = false) { travel = 0; stepped = false; need = wheel ? Self.wheelStep : Self.step }

    /// The fingers moved `dy` points (down +). The track to move: +1 down the list, −1 up it,
    /// 0 for none (under a step, or the touch already moved one).
    mutating func moved(_ dy: Double) -> Int {
        guard !stepped else { return 0 }
        travel -= dy
        guard abs(travel) >= need else { return 0 }
        stepped = true
        return travel > 0 ? 1 : -1
    }
}

/// How the Tracks area fits the height the open windows leave it. This is a viewport policy,
/// never a selection policy: all rows use the same limit, so selecting a visible header cannot
/// resize a row or shift the rows and clips below it.
///
///   full      the shared project lane height fits under the function buttons and ruler.
///   shrunk    it does not, but at least `keepBarsLane` fits: the bars stay and every drawn
///             header/lane uses the same available height.
///   strip     less room than that: the function buttons step aside, the ruler slims to
///             `stripRuler`, Label Punch's ruler hides, and every row uses the available height
///             (never under `minimumLane`). Select Track can still reveal another row.
///
/// Only the drawn heights change; the shared project height is retained for a larger viewport.
struct TracksAreaFit: Equatable {
    /// Function buttons and the punch ruler hidden, slim ruler.
    var strip = false
    /// A common upper bound for drawn lanes (nil: their saved height).
    var laneLimit: Double? = nil

    func drawnLaneHeight(_ saved: Double) -> Double {
        laneLimit.map { min(saved, $0) } ?? saved
    }

    static let full = TracksAreaFit()

    /// Two fingers over the track headers step the focus (HeaderFocusScroll) only while the open
    /// windows have shrunk the rows; at full height they scroll the rows like the lanes.
    var headersStepFocus: Bool { self != .full }
    static let stripRuler = 28.0
    static let minimumLane = LaneHeights.minHeight
    /// The least lane worth keeping the function buttons and the full ruler for.
    static let keepBarsLane = 44.0
    /// The Tracks area's least height: the strip (ruler and one shortest row, with its 2 pt gap)
    /// plus 2 pt to spare.
    static let minimumArea = stripRuler + minimumLane + 4

    /// `area`: the Tracks area's height; `bars`: function buttons + ruler as they show in full;
    /// `lane`: the project's shared row height (nil: no visible tracks or master);
    /// `extra`: what goes with each row besides the lane (the 2 pt gap, the automation lane).
    static func fit(area: Double, bars: Double, lane: Double?, extra: Double) -> TracksAreaFit {
        guard let lane, area > 0 else { return .full }
        let room = area - bars - extra
        if room >= lane { return .full }
        if room >= keepBarsLane { return TracksAreaFit(strip: false, laneLimit: room) }
        let stripRoom = area - stripRuler - extra
        let drawn = min(lane, max(minimumLane, stripRoom))
        return TracksAreaFit(strip: true, laneLimit: drawn < lane ? drawn : nil)
    }
}
