// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Several clips in the piano roll at once
//
// Two or more MIDI clips picked on the edited track (Select then tap, Shift-tap, a drag box,
// Select All): the piano roll shows every picked clip's notes as real notes at their places in
// the song and edits them together, with the same tools, keys and menus as one clip. Ghost notes
// stay for the clips that are not picked and for the other tracks.
//
// The picked clips are joined into one stand-in region (`RollJoin.id`) that runs from the first
// clip's start to the last clip's end, its content beats counted from that start. Every roll
// edit on it goes through `RollJoin.split` (Model/Session+RollJoin.swift), which puts each note
// back in a clip:
//   - a note still inside its own clip stays in it;
//   - a note moved into another picked clip goes to that clip (so it plays where it now sits);
//   - a new note (Pencil, Paint, Stamp, paste, a cut piece) goes to the clip under it;
//   - a note left in a gap between clips belongs to the clip before the gap (kept, not heard,
//     like a note past a single clip's end); the Pencil never draws in a gap.
// A clip's notes outside its bounds (trimmed away) are not shown and never touched, unless they
// sit in a gap between the picked clips, where the clip before the gap shows them.

enum RollJoin {
    /// The stand-in region's id. Never stored in a project.
    static let id = UUID(uuidString: "4A0E1D5E-0000-4000-8000-00000000C11B")!

    /// The picked MIDI clips on `track` that the roll edits together: two or more, in song
    /// order; nil when fewer are picked (the roll edits one clip as before).
    static func members(of track: Track, picked: Set<UUID>) -> [Region]? {
        guard picked.count > 1 else { return nil }
        let m = track.regions.enumerated()
            .filter { $0.element.kind == .midi && picked.contains($0.element.id) }
            .sorted { $0.element.startBeats != $1.element.startBeats ? $0.element.startBeats < $1.element.startBeats : $0.offset < $1.offset }
            .map(\.element)
        return m.count > 1 ? m : nil
    }

    /// Where a joined note came from: its clip (index into the members), its place in that
    /// clip's notes, its own id there, and the start the join gave it (content beats of the join).
    struct Source: Equatable {
        var member: Int
        var index: Int
        var noteID: UUID
        var joinedStart: Double
    }

    struct Joined {
        /// The stand-in region the roll draws and edits.
        var region: Region
        /// Where each of `region.notes` came from (same order).
        var sources: [Source]
        /// For each clip, for each of its notes: its place in `region.notes`, or -1 (not shown).
        var slots: [[Int]]
    }

    /// The song beat a clip's note starts at.
    static func songStart(_ n: MidiNote, in r: Region) -> Double { r.startBeats + n.startBeats - r.offsetBeats }

    /// A clip's bounds in song beats (kept apart from the clip, so the rules below never copy one).
    struct Span: Equatable {
        var start: Double
        var end: Double
        func holds(_ s: Double) -> Bool { s >= start && s < end }
    }

    static func spans(_ members: [Region]) -> [Span] { members.map { Span(start: $0.startBeats, end: $0.endBeats) } }

    /// The clip whose bounds hold song beat `s` (the later-starting one where clips overlap).
    static func covering(_ s: Double, _ spans: [Span]) -> Int? {
        var k = spans.count - 1
        while k >= 0 { if spans[k].holds(s) { return k }; k -= 1 }
        return nil
    }

    /// Song beat `s` is inside one of the picked clips (not in a gap between them).
    static func covers(_ s: Double, _ members: [Region]) -> Bool { covering(s, spans(members)) != nil }

    /// The clip a note at song beat `s` belongs to: its own clip `owner` while it is inside it,
    /// else the clip under it, else (in a gap) the clip before it.
    static func destination(_ s: Double, owner: Int?, _ spans: [Span]) -> Int {
        if let o = owner, spans[o].holds(s) { return o }
        if let c = covering(s, spans) { return c }
        var k = spans.count - 1
        while k > 0, spans[k].start > s { k -= 1 }
        return max(0, k)
    }

    /// Is a note of clip `member` starting at song beat `s` shown (and edited) in the joined roll?
    private static func shown(_ s: Double, member: Int, _ spans: [Span], start: Double, end: Double) -> Bool {
        if spans[member].holds(s) { return true }
        guard s >= start, s < end, covering(s, spans) == nil else { return false }
        return destination(s, owner: nil, spans) == member
    }

    /// The joined region of `members` (two or more clips, song order). Note ids stay the clips'
    /// own; a second note with an id already shown (clips cut from one clip share ids) gets an id
    /// made from its clip's and its own, the same at every join.
    static func join(_ members: [Region]) -> Joined {
        let start = members.map(\.startBeats).min() ?? 0
        let end = members.map(\.endBeats).max() ?? start
        let total = members.reduce(0) { $0 + $1.notes.count }
        var notes: [MidiNote] = [], sources: [Source] = []
        notes.reserveCapacity(total); sources.reserveCapacity(total)
        var seen = NoteIDIndex(capacity: total)
        var slots: [[Int]] = []
        let bounds = spans(members)
        for (m, r) in members.enumerated() {
            var slot = [Int](repeating: -1, count: r.notes.count)
            for (i, n) in r.notes.enumerated() {
                let s = songStart(n, in: r)
                guard shown(s, member: m, bounds, start: start, end: end) else { continue }
                var j = n
                j.startBeats = s - start
                if !seen.insert(j.id, notes.count) { j.id = mixed(r.id, n.id); _ = seen.insert(j.id, notes.count) }
                slot[i] = notes.count
                sources.append(Source(member: m, index: i, noteID: n.id, joinedStart: j.startBeats))
                notes.append(j)
            }
            slots.append(slot)
        }
        var region = Region(kind: .midi, name: "\(members.count) Clips", startBeats: start, lengthBeats: max(0, end - start))
        region.id = id
        region.color = members.first?.color
        region.notes = notes
        return Joined(region: region, sources: sources, slots: slots)
    }

    /// Puts the joined notes `edited` back into `members` (the clips `joined` was made from; it
    /// is joined again when not given): each note in the clip it belongs to (see the top of this
    /// file), in content beats of that clip. Notes that kept their place keep their exact start
    /// and their order in their clip, so an edit that changes nothing leaves every clip exactly as
    /// it was. Notes not shown are kept.
    static func split(_ edited: [MidiNote], into members: inout [Region], joined given: Joined? = nil) {
        guard !members.isEmpty else { return }
        let joined = given ?? join(members)
        let before = joined.region.notes
        let start = joined.region.startBeats
        let bounds = spans(members)
        // Which joined note each edited note is (by id). Most edits keep the notes in their
        // order, so that is tried first; a look-up by id only when it fails.
        var from = [Int](repeating: -1, count: edited.count)
        if edited.count >= before.count, zip(edited, before).allSatisfy({ $0.id == $1.id }) {
            for k in before.indices { from[k] = k }
        } else {
            var at = NoteIDIndex(capacity: before.count)
            for (k, n) in before.enumerated() { _ = at.insert(n.id, k) }
            for (e, n) in edited.enumerated() { from[e] = at[n.id] ?? -1 }
        }
        // Where each edited note goes, in that clip's terms; and which edited note each joined note became.
        var dest = [Int](repeating: 0, count: edited.count)
        var placed = edited
        var editedAt = [Int](repeating: -1, count: before.count)
        for (e, j) in edited.enumerated() {
            let src = from[e] >= 0 ? joined.sources[from[e]] : nil
            let s = start + j.startBeats
            let d = destination(s, owner: src?.member, bounds)
            dest[e] = d
            if let src, src.member == d {
                placed[e].id = src.noteID
                // Unmoved: its exact start (no rounding through song beats).
                placed[e].startBeats = j.startBeats == src.joinedStart ? members[d].notes[src.index].startBeats
                                                                       : max(0, s - members[d].startBeats + members[d].offsetBeats)
            } else {
                placed[e].startBeats = max(0, s - members[d].startBeats + members[d].offsetBeats)
            }
            if from[e] >= 0, editedAt[from[e]] < 0 { editedAt[from[e]] = e }
        }
        var used = [Bool](repeating: false, count: edited.count)
        for m in members.indices {
            let old = members[m].notes
            let slot = m < joined.slots.count ? joined.slots[m] : []
            var out: [MidiNote] = []
            out.reserveCapacity(old.count)
            for (i, n) in old.enumerated() {
                let k = i < slot.count ? slot[i] : -1
                guard k >= 0 else { out.append(n); continue }                 // not shown: kept
                let e = editedAt[k]
                if e >= 0, dest[e] == m { out.append(placed[e]); used[e] = true }   // edited in place; else deleted or moved away
            }
            // New notes and notes moved in from another clip go at the end.
            var arrived = Set<UUID>()
            for e in edited.indices where !used[e] && dest[e] == m {
                out.append(placed[e]); used[e] = true; arrived.insert(placed[e].id)
            }
            // A note moved in may share its id with a note this clip keeps hidden (clips cut from
            // one clip share ids): the hidden one takes a new id, so every edit finds one note.
            if !arrived.isEmpty {
                for i in old.indices where (i < slot.count ? slot[i] : -1) < 0 && arrived.contains(old[i].id) {
                    if let k = out.firstIndex(where: { $0.id == old[i].id }) { out[k].id = mixed(out[k].id, RollJoin.id) }
                }
            }
            members[m].notes = out
        }
    }

    /// An id made from two ids (byte by byte), the same every time for the same pair.
    static func mixed(_ a: UUID, _ b: UUID) -> UUID {
        var x = a.uuid, y = b.uuid
        withUnsafeMutableBytes(of: &x) { xb in
            withUnsafeBytes(of: &y) { yb in for k in 0..<16 { xb[k] ^= yb[k] } }
        }
        // Marked as a random (version 4) id like every other.
        withUnsafeMutableBytes(of: &x) { xb in xb[6] = (xb[6] & 0x0F) | 0x40; xb[8] = (xb[8] & 0x3F) | 0x80 }
        return UUID(uuid: x)
    }
}

extension RollJoin {
    /// The last join, kept: a drag step's edit joins the very clips the redraw before it joined,
    /// so each step joins once (for the redraw) instead of twice. Clips that haven't changed
    /// compare equal at once (their note arrays are the same storage).
    final class Cache {
        private var last: (members: [Region], joined: Joined)?
        func joined(_ members: [Region]) -> Joined {
            if let last, last.members == members { return last.joined }
            let j = RollJoin.join(members)
            last = (members, j)
            return j
        }
    }
}

/// Note id → place, for the join's thousands of look-ups a drag step: an open-addressed table
/// keyed on the id's own (random) bits, a few times cheaper than a Set or Dictionary of UUIDs,
/// which hash every id through the general-purpose hasher.
struct NoteIDIndex {
    private var keys: [(UInt64, UInt64)]
    private var values: [Int]
    private let mask: Int

    init(capacity: Int) {
        var size = 16
        while size < capacity * 2 { size <<= 1 }
        keys = Array(repeating: (0, 0), count: size)
        values = Array(repeating: -1, count: size)
        mask = size - 1
    }

    private static func halves(_ id: UUID) -> (UInt64, UInt64) {
        withUnsafeBytes(of: id.uuid) { ($0.loadUnaligned(fromByteOffset: 0, as: UInt64.self), $0.loadUnaligned(fromByteOffset: 8, as: UInt64.self)) }
    }

    /// Adds `id` → `value`; false (and nothing changes) when `id` is already in.
    mutating func insert(_ id: UUID, _ value: Int) -> Bool {
        let k = Self.halves(id)
        var i = Int(truncatingIfNeeded: k.0 ^ (k.1 &>> 7)) & mask
        while values[i] >= 0 {
            if keys[i] == k { return false }
            i = (i + 1) & mask
        }
        keys[i] = k
        values[i] = value
        return true
    }

    subscript(_ id: UUID) -> Int? {
        let k = Self.halves(id)
        var i = Int(truncatingIfNeeded: k.0 ^ (k.1 &>> 7)) & mask
        while values[i] >= 0 {
            if keys[i] == k { return values[i] }
            i = (i + 1) & mask
        }
        return nil
    }
}
