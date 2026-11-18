// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - Reverse MIDI: the pure rule
//
// Region menu › Reverse MIDI (UI/TracksMenus.swift) plays a MIDI clip's events back to front.
// It is not an audio flip: every note keeps its pitch, velocity, chance and length and still
// strikes from its own start; only where it sits moves. The clip's heard window (its content from
// the offset, one repeat when looped) is mirrored about its centre, so the note that ended the
// window now begins it. Doing it twice puts every note back exactly.
//
// Controllers (pedal, wheels, bend, pressure) are step values that hold until the next event,
// so they are mirrored as values over time, not as points: what held at the window's end now
// holds at its start. Events outside the window (never heard) stay where they are.
//
// Session's side (selection, one undo) is Model/Session+AudioClipMenu.swift; checked by
// tools/clipmenu/check.sh (R CLIP MENU).

enum ClipReverse {

    /// The heard window of a MIDI clip's content, in content beats: from the offset, one repeat
    /// when looped, else the clip's length.
    static func window(_ r: Region) -> (start: Double, end: Double) {
        let span = r.looped ? max(r.loopLengthBeats > 0 ? r.loopLengthBeats : r.lengthBeats, Region.minimumLengthBeats) : r.lengthBeats
        return (r.offsetBeats, r.offsetBeats + span)
    }

    /// The clip with its notes, controllers and every take mirrored inside its heard window.
    static func reversedMIDI(_ r: Region) -> Region {
        guard r.kind == .midi else { return r }
        let w = window(r)
        var x = r
        x.notes = mirrored(r.notes, start: w.start, end: w.end)
        x.controls = mirrored(r.controls, start: w.start, end: w.end)
        x.midiTakes = r.midiTakes.map { t in
            var m = t
            m.notes = mirrored(t.notes, start: w.start, end: w.end)
            m.controls = mirrored(t.controls, start: w.start, end: w.end)
            return m
        }
        return x
    }

    /// Notes that reach into `start…end` move to `start + end − their end`; length, pitch and
    /// velocity stay. A note crossing an edge is mirrored whole and crosses the other edge, so
    /// the same notes are picked again and a second reverse restores every one.
    static func mirrored(_ notes: [MidiNote], start: Double, end: Double) -> [MidiNote] {
        let eps = 1e-9
        return notes.map { n in
            guard n.startBeats < end - eps, n.endBeats > start + eps else { return n }
            var m = n
            m.startBeats = start + end - n.endBeats
            return m
        }.sorted { $0.startBeats != $1.startBeats ? $0.startBeats < $1.startBeats : $0.pitch < $1.pitch }
    }

    /// Controller events inside `start…end`, per controller, mirrored as held values: the value
    /// at the window's end now opens it, and each change lands where the change before it ended.
    /// The value held when the window opens (the last event before it, else the controller's
    /// rest value) closes it again. Events outside stay as they are; the result is in time order.
    static func mirrored(_ controls: [MidiControl], start: Double, end: Double) -> [MidiControl] {
        let eps = 1e-9
        let inside = { (c: MidiControl) in c.beat >= start - eps && c.beat <= end + eps }
        var out = controls.filter { !inside($0) }
        let byController = Dictionary(grouping: controls.filter(inside), by: \.controller)
        for controller in byController.keys.sorted() {
            let events = byController[controller]!.sorted { $0.beat < $1.beat }
            guard let last = events.last else { continue }
            let before = controls.filter { $0.controller == controller && $0.beat < start - eps }.max { $0.beat < $1.beat }
            let opening = before?.value ?? MidiControl.resetValue(controller) ?? events[0].value
            var made = [MidiControl(beat: start, controller: controller, value: last.value)]
            for i in stride(from: events.count - 1, to: 0, by: -1) {
                made.append(MidiControl(beat: start + end - events[i].beat, controller: controller, value: events[i - 1].value))
            }
            made.append(MidiControl(beat: start + end - events[0].beat, controller: controller, value: opening))
            // Two events on one beat: the later in the list wins, as it does when played.
            var kept: [MidiControl] = []
            for c in made {
                if let p = kept.last, abs(p.beat - c.beat) < eps { kept[kept.count - 1] = c } else { kept.append(c) }
            }
            out += kept
        }
        return out.enumerated().sorted { a, b in
            a.element.beat != b.element.beat ? a.element.beat < b.element.beat : a.offset < b.offset
        }.map(\.element)
    }
}
