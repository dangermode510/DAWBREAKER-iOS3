// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Exporting in the background: what waits while a render owns the graph
//
// An offline render (Export Mix, stems, immersive, Freeze, Bounce in Place, Join, Commit) plays
// the song through the live graph on the render queue, with the device paused. An export lets the
// song be edited meanwhile; nothing edited may reach the graph until the render is done, or the
// file would pick it up part way through. So the engine holds, on the main thread:
//   the song        each `apply` keeps only the newest project; the render's end applies it
//   messages        mixer moves, tempo, cycle, monitor… kept in order (the oldest dropped past
//                   `capacity`: each repeats a current value, so the newest ones are what count)
//   the playhead    a locate (or Go to Beginning) made meanwhile: where the transport is put
//                   back instead of where it was when the render started
//   play / record   dropped (the session refuses them with a message while a render runs)
// Pure, Foundation only; checked by tools/renderhold/check.sh.

struct RenderHold<Song, Message> {
    /// What a message is while a render runs.
    enum Kind {
        /// Held and sent, in order, when the render is done.
        case hold
        /// A playhead move: the last one is where the transport goes back to.
        case position(beats: Double)
        /// Thrown away (play, stop, record).
        case drop
    }

    static var capacity: Int { 4096 }

    private(set) var project: Song? = nil
    private(set) var messages: [Message] = []
    private(set) var position: Double? = nil

    var isEmpty: Bool { project == nil && messages.isEmpty && position == nil }

    /// The newest song to apply when the render ends (an older one held is replaced).
    mutating func hold(project p: Song) { project = p }

    mutating func hold(_ message: Message, _ kind: Kind) {
        switch kind {
        case .hold:
            if messages.count >= Self.capacity { messages.removeFirst(messages.count - Self.capacity + 1) }
            messages.append(message)
        case .position(let beats): position = max(0, beats)
        case .drop: break
        }
    }

    /// Everything held, handed over once, and the hold emptied.
    mutating func release() -> (project: Song?, messages: [Message], position: Double?) {
        defer { self = RenderHold() }
        return (project, messages, position)
    }
}
