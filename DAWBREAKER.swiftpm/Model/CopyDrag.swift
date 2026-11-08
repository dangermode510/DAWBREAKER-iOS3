// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation
#if canImport(CoreGraphics)
import CoreGraphics
#endif

// MARK: - Shift-drag to copy
//
//   Regions        Shift-drag an audio or MIDI region by its middle: a copy lands where it is let
//                  go and the original stays. The edges keep their own jobs (trim, loop, stretch),
//                  so grab the middle. A selected region carries the whole selection.
//   Notes          Piano roll: Shift-drag notes to copy them to a new pitch and / or time.
//   Release order  The copy is decided when the drag is let go: Shift still down = a copy; Shift
//                  let go first = a plain move. While dragging, the drawing follows the key (an
//                  outline where the copy lands while Shift is down, the dragged item itself
//                  moving while it is up). ⌥ still copies the same way.
//   Automation     Shift-click another parameter in a lane's parameter menu: the curve shown is
//                  copied onto that parameter (scaled from one range to the other) and shown.
//                  The menu's Copy Curve To › does the same without a key. Shift-drag points
//                  copies them.
//   Plug-ins       Shift-drag a plug-in (hold its unit bar in the Efx Rack, or hold a Quick Track
//                  card) onto another track's header, mixer strip or Quick Track row: a copy with
//                  all its settings goes onto that track. Inside the rack it lands on the slot.
//   Channel strip  Shift-drag a track header or a mixer strip's name plate onto another track:
//                  the channel strip setting (plug-ins, instrument, console, input trim, as Copy
//                  Channel Strip Setting) is copied onto it and the track order stays as it was.
//   Touch          The Shift key in the control bar: hold it with one finger while another
//                  drags (let go of it before lifting = a move), or double-tap it to latch it on
//                  for a mouse or one hand (tap again to let go). Mouse and trackpad: the keyboard's
//                  Shift, or the latched key.

/// The on-screen Shift key's press rules: down while held; two quick taps latch it on, any
/// tap while latched lets go. Pure (the self-test drives it with made-up times).
struct ShiftKeyLatch: Equatable {
    private(set) var held = false
    private(set) var latched = false
    private var pressedAt: TimeInterval = 0
    private var lastTapAt: TimeInterval = -10

    /// A press shorter than this is a tap; two taps closer than `doubleTap` latch the key.
    static let tapTime: TimeInterval = 0.3
    static let doubleTap: TimeInterval = 0.4

    var down: Bool { held || latched }

    mutating func press(at now: TimeInterval) {
        pressedAt = now
        held = true
    }

    mutating func release(at now: TimeInterval) {
        held = false
        if latched { latched = false; lastTapAt = -10; return }
        guard now - pressedAt < ShiftKeyLatch.tapTime else { lastTapAt = -10; return }
        if now - lastTapAt < ShiftKeyLatch.doubleTap { latched = true; lastTapAt = -10 } else { lastTapAt = now }
    }

    mutating func reset() { self = ShiftKeyLatch() }
}

/// Where tracks sit on screen (window points): track headers, mixer strips, Quick Track rows
/// register themselves, and a Shift-drag of a plug-in or a channel strip asks which track is
/// under the finger when it is let go. Windows drawn over them (the floating rack) register as
/// shields: a point under a shield is on no track. Not observed by anything.
///
/// A target is read only when a drop asks (`reader`, the view's frame right now): nothing is
/// recorded while lanes and strips scroll (every row used to report its frame on every scroll
/// step). A reader that returns nil (its view has gone) counts as no target.
final class TrackDropTargets {
    private var frames: [UUID: (track: UUID, reader: () -> CGRect?)] = [:]
    private var shields: [UUID: () -> CGRect?] = [:]

    func set(_ key: UUID, track: UUID, frame: CGRect) { frames[key] = (track, { frame }) }
    func set(_ key: UUID, track: UUID, reader: @escaping () -> CGRect?) { frames[key] = (track, reader) }
    func setShield(_ key: UUID, frame: CGRect) { shields[key] = { frame } }
    func setShield(_ key: UUID, reader: @escaping () -> CGRect?) { shields[key] = reader }
    func remove(_ key: UUID) { frames[key] = nil; shields[key] = nil }

    /// The track under `p`, other than `excluding`; nil over empty space or under a shield.
    func track(at p: CGPoint, excluding: UUID? = nil, ignoringShield shield: UUID? = nil) -> UUID? {
        if shields.contains(where: { $0.key != shield && ($0.value()?.contains(p) ?? false) }) { return nil }
        // The smallest frame wins (a Quick Track row inside a larger panel, a strip in a mixer).
        var best: (track: UUID, area: CGFloat)? = nil
        for (_, entry) in frames where entry.track != excluding {
            guard let f = entry.reader(), f.contains(p) else { continue }
            let area = f.width * f.height
            if best == nil || area < best!.area { best = (entry.track, area) }
        }
        return best?.track
    }
}

/// Automation curves from one parameter onto another: each value keeps its place in its range
/// (the top of one range is the top of the other), the beats stay, every point gets a new id.
enum AutomationCopy {
    static func converted(_ points: [AutomationPoint], from a: ClosedRange<Double>, to b: ClosedRange<Double>) -> [AutomationPoint] {
        let span = a.upperBound - a.lowerBound
        return points.sorted { $0.beat < $1.beat }.map { p in
            let t = span > 0 ? min(1, max(0, (p.value - a.lowerBound) / span)) : 0
            return AutomationPoint(beat: p.beat, value: b.lowerBound + t * (b.upperBound - b.lowerBound))
        }
    }
}

/// A piano roll note drag, Shift deciding at every step (and at the end) whether it is a move or
/// a copy. Pure: the self-test drives it.
enum NoteCopyDrag {
    /// The region's notes for a drag of `originals` to `moved` (same ids): a move puts the
    /// originals where they were dragged; a copy keeps the originals where they were and adds a
    /// copy of each (id from `copyIDs`) at the dragged place. Notes not in the drag are kept.
    static func notes(_ notes: [MidiNote], originals: [UUID: MidiNote], moved: [UUID: MidiNote],
                      copyIDs: [UUID: UUID], copy: Bool) -> [MidiNote] {
        let copyIDSet = Set(copyIDs.values)
        var out = notes.filter { !copyIDSet.contains($0.id) }
        for i in out.indices {
            guard let o = originals[out[i].id] else { continue }
            out[i] = copy ? o : (moved[o.id] ?? o)
        }
        if copy {
            for (id, m) in moved.sorted(by: { $0.value.startBeats < $1.value.startBeats }) {
                guard let cid = copyIDs[id] else { continue }
                var c = m
                c.id = cid
                out.append(c)
            }
        }
        return out
    }
}

