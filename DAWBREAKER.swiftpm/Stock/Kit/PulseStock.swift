// Copyright © 2026 Tyrone Dangerfield. All rights reserved. DAWBREAKER™ is a trademark of Tyrone Dangerfield.
import Foundation

// MARK: - PULSE: the work behind the face (Engine/Kit/PulseDSP.swift)
//
// Main thread. A lane's drawn curve lives in the song (`KitExtras.numbers`, `Pulse.curveKey`);
// on every change of the plug-in's state the four drawn curves are turned into tables and handed
// to the DSP whenever they differ from the last hand-over (undo, a song opening, an edit).
// The face edits curves through `PulseCurveEdit`: one undo step per drag.

enum PulseWork {
    /// The curve a lane plays now: its SHAPE, or its drawn curve (a lane never drawn starts from
    /// the SHAPE it had, so DRAWN never sounds empty).
    static func curve(_ model: KitModel, lane: Int) -> Pulse.Curve {
        let shape = Int(model.value(Pulse.laneShapeIDs[lane]).rounded())
        if shape != 0 { return Pulse.shape(shape) }
        return drawn(model.extras, lane: lane)
    }

    static func drawn(_ extras: KitExtras, lane: Int) -> Pulse.Curve {
        if let flat = extras.numbers[Pulse.curveKey(lane)], flat.count >= 8 { return Pulse.Curve(flat) }
        return Pulse.shape([1, 8, 5, 7][lane])
    }

    static func update(_ inst: KitInstance) {
        let curves = (0..<4).map { drawn(inst.model.extras, lane: $0) }
        let key = curves.map { "\($0.flat.hashValue)" }.joined(separator: ",")
        guard inst.cache["pulseCurvesKey"] as? String != key else { return }
        inst.cache["pulseCurvesKey"] = key
        inst.hand(PulseCurves(curves))
    }
}
